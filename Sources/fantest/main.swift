import Foundation
import SMCKit

// fantest status              show fans and hottest sensor (no root)
// sudo fantest run [fan] [rpm]  spin one fan for 10 s, then hand it back
// sudo fantest restore        hand all fans back to macOS

let abortCelsius: Float = 95
let holdSeconds = 10
var interrupted: sig_atomic_t = 0

func say(_ text: String) { print(text); fflush(stdout) }
func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data("error: \(text)\n".utf8))
    exit(1)
}
func requireRoot() { if geteuid() != 0 { fail("needs root, run it with sudo") } }

func macsFanControlRunning() -> Bool {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    task.arguments = ["-x", "Macs Fan Control"]
    task.standardOutput = FileHandle.nullDevice
    do { try task.run() } catch { return false }
    task.waitUntilExit()
    return task.terminationStatus == 0
}

func printStatus(_ fans: FanController, _ sensors: DieSensors) throws {
    for i in 0..<(try fans.fanCount()) {
        let s = try fans.state(i)
        say("fan \(i): \(Int(s.rpm)) RPM  target \(Int(s.target))  range \(Int(s.min))-\(Int(s.max))  mode \(s.mode)")
    }
    say("unlock flag: \(fans.isUnlocked() ? "on" : "off")")
    if let hot = sensors.hottest() {
        say(String(format: "hottest of %d die sensors: %@ %.1f°C", sensors.keys.count, hot.key, hot.celsius))
    } else {
        say("no die sensors found")
    }
}

func restore(_ fans: FanController) -> Bool {
    fans.restoreAll()
}

func runTest(_ fans: FanController, _ sensors: DieSensors, fan: Int, rpm: Float) -> Bool {
    var reached = false
    do {
        say("taking control of fan \(fan)...")
        try fans.drive([fan: rpm], isCancelled: { interrupted != 0 }, log: say)
        let target = try fans.state(fan).target
        say("target set to \(Int(target)) RPM, holding \(holdSeconds) s (Ctrl-C stops early)")
        for second in 1...holdSeconds {
            for _ in 0..<10 where interrupted == 0 { Thread.sleep(forTimeInterval: 0.1) }
            if interrupted != 0 { say("interrupted"); break }
            let s = try fans.state(fan)
            guard let hot = sensors.hottest() else { say("lost temperature readings, stopping"); break }
            say(String(format: "%2ds  %d RPM  mode %d  %.1f°C", second, Int(s.rpm), Int(s.mode), hot.celsius))
            if abs(s.rpm - target) <= target * 0.1 { reached = true }
            if hot.celsius >= abortCelsius { say("too hot, stopping"); break }
        }
    } catch {
        say("failed: \(error)")
    }
    return reached
}

let args = Array(CommandLine.arguments.dropFirst())
do {
    let smc = try SMC()
    let fans = FanController(smc: smc)

    switch args.first ?? "status" {
    case "status":
        try printStatus(fans, try DieSensors(smc: smc))

    case "restore":
        requireRoot()
        guard restore(fans) else { fail("fans not confirmed back in automatic; restart the Mac to reset them") }
        say("fans are back under macOS control")

    case "run":
        requireRoot()
        if macsFanControlRunning() { fail("Macs Fan Control is running; set it to Automatic and quit it first") }
        let count = try fans.fanCount()
        guard let fan = args.count > 1 ? Int(args[1]) : 0, (0..<count).contains(fan) else {
            fail("fan must be 0-\(count - 1)")
        }
        guard let rpm = args.count > 2 ? Float(args[2]) : 3000, rpm.isFinite, rpm > 0 else {
            fail("rpm must be a positive number")
        }
        let sensors = try DieSensors(smc: smc)
        guard let hot = sensors.hottest() else { fail("no temperature readings, refusing to run") }
        guard hot.celsius < abortCelsius else { fail("already at \(Int(hot.celsius))°C, let it cool first") }
        for i in 0..<count where try fans.state(i).mode == 1 {
            fail("fan \(i) is already in manual mode; run 'sudo fantest restore' first")
        }

        for sig in [SIGINT, SIGTERM, SIGHUP] { signal(sig) { _ in interrupted = 1 } }
        signal(SIGPIPE, SIG_IGN)
        try printStatus(fans, sensors)
        let reached = runTest(fans, sensors, fan: fan, rpm: rpm)
        say("handing fans back to macOS...")
        let restored = restore(fans)
        try printStatus(fans, sensors)
        say(reached ? "RESULT: fan control works" : "RESULT: fan did not reach target")
        guard restored else { fail("restore not confirmed; run 'sudo fantest restore' or restart the Mac") }
        exit(reached ? 0 : 1)

    default:
        fail("usage: fantest [status | run [fan] [rpm] | restore]")
    }
} catch {
    fail("\(error)")
}
