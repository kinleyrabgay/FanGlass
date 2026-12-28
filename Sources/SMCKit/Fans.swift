import Foundation

public struct FanState {
    public let index: Int
    public let rpm, target, min, max: Float
    /// 0 = automatic, 1 = manual, 3 = owned by macOS (thermalmonitord).
    public let mode: UInt8
}

/// The part of the SMC that fan control needs, so it can be tested without hardware.
public protocol FanHardware: AnyObject {
    func float(_ key: String) throws -> Float
    func uint8(_ key: String) throws -> UInt8
    func setFloat(_ key: String, _ value: Float) throws
    func setUInt8(_ key: String, _ value: UInt8) throws
    func exists(_ key: String) -> Bool
}

extension SMC: FanHardware {}

public final class FanController {
    private let smc: FanHardware
    private static let unlockKey = "Ftst"
    /// How long an accepted request for manual mode may take to show up.
    private static let modeSettleTime: TimeInterval = 2
    private var lastManualRequest = Date.distantPast

    public init(smc: FanHardware) { self.smc = smc }

    public func fanCount() throws -> Int { Int(try smc.uint8("FNum")) }

    public func state(_ fan: Int) throws -> FanState {
        FanState(index: fan,
                 rpm: try smc.float("F\(fan)Ac"),
                 target: try smc.float("F\(fan)Tg"),
                 min: try smc.float("F\(fan)Mn"),
                 max: try smc.float("F\(fan)Mx"),
                 mode: try smc.uint8("F\(fan)Md"))
    }

    public func isUnlocked() -> Bool { (try? smc.uint8(Self.unlockKey)) == 1 }

    /// Takes the given fans from macOS and sets their speeds, clamped to the hardware range.
    ///
    /// Handing over takes macOS a few seconds, and two SMC quirks matter here: a mode change can
    /// show up late, and asking for manual mode again once it is set is rejected. So every pass
    /// looks at the real state first, and only asks for what is still missing. A fan gets its
    /// speed as soon as it is ours, because manual mode starts with a target of 0 RPM.
    public func drive(_ targets: [Int: Float], timeout: TimeInterval = 20,
                      isCancelled: () -> Bool = { false },
                      log: (String) -> Void = { _ in }) throws {
        let start = Date()
        var owned: Set<Int> = []
        var lastError: Error?
        while true {
            if isCancelled() { throw FanError.cancelled }
            var isDone = true
            var needsUnlock = false
            for (fan, rpm) in targets.sorted(by: { $0.key < $1.key }) {
                if try !isManual(fan) {
                    do {
                        try smc.setUInt8("F\(fan)Md", 1)
                        lastManualRequest = Date()
                    } catch { lastError = error }
                    guard try isManual(fan) else {
                        isDone = false
                        needsUnlock = true
                        continue
                    }
                }
                let state = try state(fan)
                let wanted = Swift.min(Swift.max(rpm, state.min), state.max)
                if abs(state.target - wanted) >= 1 {
                    do { try smc.setFloat("F\(fan)Tg", wanted) } catch { lastError = error }
                    guard abs(try smc.float("F\(fan)Tg") - wanted) < 1 else {
                        isDone = false
                        continue
                    }
                    if owned.insert(fan).inserted {
                        log(String(format: "fan %d set to %.0f RPM after %.1f s", fan, wanted, Date().timeIntervalSince(start)))
                    }
                }
            }
            if isDone { return }
            if needsUnlock && !isUnlocked() {
                try smc.setUInt8(Self.unlockKey, 1)
                log("asked macOS to release the fans")
            }
            if Date().timeIntervalSince(start) > timeout {
                log("gave up: \(lastError.map { "\($0)" } ?? "no error reported")")
                throw FanError.notReleased
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// Gives every fan back to macOS and waits until that is confirmed. Returns false if it is not.
    public func restoreAll(timeout: TimeInterval = 5) -> Bool {
        let start = Date()
        repeat {
            if let count = try? fanCount() {
                let manual = (0..<count).filter { (try? isManual($0)) != false }
                for fan in manual { try? smc.setUInt8("F\(fan)Md", 0) }
                if smc.exists(Self.unlockKey), (try? smc.uint8(Self.unlockKey)) != 0 {
                    try? smc.setUInt8(Self.unlockKey, 0)
                } else if manual.isEmpty, Date().timeIntervalSince(lastManualRequest) > Self.modeSettleTime {
                    // Any earlier, a cancelled request could still turn a fan manual behind us.
                    return true
                }
            }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date().timeIntervalSince(start) < timeout
        return false
    }

    private func isManual(_ fan: Int) throws -> Bool { try smc.uint8("F\(fan)Md") == 1 }
}

public enum FanError: Error, CustomStringConvertible {
    case notReleased, cancelled
    public var description: String {
        switch self {
        case .notReleased: return "macOS has not released the fans yet. Trying again…"
        case .cancelled: return "Cancelled"
        }
    }
}

/// Reads the CPU (Tp*, Te*) and GPU (Tg*) die sensors.
/// Tf* is left out on purpose: on M3 Pro several of those keys are constants, not temperatures.
public final class DieSensors {
    private let smc: SMC
    public let keys: [String]

    public init(smc: SMC) throws {
        self.smc = smc
        keys = try smc.allKeys().filter { key in
            ["Tp", "Te", "Tg"].contains { key.hasPrefix($0) }
                && (try? smc.float(key)).map(Self.plausible) == true
        }
    }

    public func readings() -> [(key: String, celsius: Float)] {
        keys.compactMap { key in (try? smc.float(key)).map { (key: key, celsius: $0) } }
            .filter { Self.plausible($0.celsius) }
    }

    public func hottest() -> (key: String, celsius: Float)? {
        readings().max { $0.celsius < $1.celsius }
    }

    private static func plausible(_ celsius: Float) -> Bool { celsius > 10 && celsius < 130 }
}
