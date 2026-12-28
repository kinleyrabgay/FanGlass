import Foundation
import HelperProtocol
import SMCKit
import os

// Root helper. Only sets fan speeds, always within the hardware range, and hands
// fans back to macOS when the app quits, goes silent, or temperatures are unreadable.

let log = Logger(subsystem: HelperInfo.label, category: "helper")

final class FanService: @unchecked Sendable {
    private static let hotCelsius: Float = 100
    private static let cooledCelsius: Float = 90
    /// Exists while fans are manual, so a restart after a crash knows to clean up.
    private static let marker = "/var/run/com.fanglass.helper.active"

    let queue = DispatchQueue(label: "com.fanglass.helper.fans")
    private let smc: SMC
    private let fans: FanController
    private let fanCount: Int
    private var sensors: DieSensors?
    private var timer: DispatchSourceTimer?
    private var owner: ObjectIdentifier?
    private var requested: [Float] = []
    private var lastApply = DispatchTime.now()
    private var overheated = false
    private let cancellations = OSAllocatedUnfairLock(initialState: 0)

    init() throws {
        smc = try SMC()
        fans = FanController(smc: smc)
        fanCount = try fans.fanCount()
        if FileManager.default.fileExists(atPath: Self.marker) {
            log.notice("cleaning up after an unexpected exit")
            _ = restore()
        }
    }

    func apply(_ rpms: [Double], from client: ObjectIdentifier) -> (String?, Bool) {
        guard rpms.count == fanCount, rpms.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            return ("Invalid fan speeds", overheated)
        }
        do {
            if sensors == nil { sensors = try DieSensors(smc: smc) }
            guard updateOverheat() else {
                _ = restore()
                return ("Temperatures unreadable, macOS is running the fans", false)
            }
            owner = client
            requested = rpms.map(Float.init)
            FileManager.default.createFile(atPath: Self.marker, contents: nil)
            try push()
            lastApply = .now()
            startTimer()
            return (nil, overheated)
        } catch {
            log.error("apply failed: \(String(describing: error), privacy: .public)")
            _ = restore()
            return ("\(error)", false)
        }
    }

    func restore() -> String? {
        timer?.cancel()
        timer = nil
        owner = nil
        requested = []
        overheated = false
        guard fans.restoreAll() else {
            log.error("fans not confirmed back under macOS control")
            return "macOS has not taken the fans back yet"
        }
        try? FileManager.default.removeItem(atPath: Self.marker)
        return nil
    }

    func clientLeft(_ client: ObjectIdentifier) {
        if owner == client { _ = restore() }
    }

    /// Every fan is driven together: once unlocked, macOS stops managing all of them.
    private func push() throws {
        let speeds = try (0..<fanCount).map { overheated ? try fans.state($0).max : requested[$0] }
        let generation = cancellations.withLock { $0 }
        try fans.drive(Dictionary(uniqueKeysWithValues: speeds.enumerated().map { ($0.offset, $0.element) }),
                       isCancelled: { [cancellations] in cancellations.withLock { $0 } != generation },
                       log: { log.notice("\($0, privacy: .public)") })
    }

    /// Stops a handover that is waiting for macOS. Safe to call from any thread.
    func cancelHandover() { cancellations.withLock { $0 += 1 } }

    /// Returns false if no temperature could be read.
    private func updateOverheat() -> Bool {
        guard let hot = sensors?.hottest()?.celsius else { return false }
        if hot >= Self.hotCelsius { overheated = true }
        if hot < Self.cooledCelsius { overheated = false }
        return true
    }

    private func startTimer() {
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + 1, repeating: 1)
        source.setEventHandler { [weak self] in self?.tick() }
        source.resume()
        timer = source
    }

    private func tick() {
        if DispatchTime.now() > lastApply + HelperInfo.leaseSeconds {
            log.notice("app went silent, restoring")
            _ = restore()
            return
        }
        let before = overheated
        guard updateOverheat() else { _ = restore(); return }
        if overheated != before {
            do { try push() } catch { _ = restore() }
        }
    }
}

final class ClientHandler: NSObject, FanHelperProtocol {
    private let service: FanService
    init(service: FanService) { self.service = service }

    func version(reply: @escaping (Int) -> Void) { reply(HelperInfo.version) }

    func apply(rpms: [Double], reply: @escaping (String?, Bool) -> Void) {
        service.queue.async { [self] in
            let (error, hot) = service.apply(rpms, from: ObjectIdentifier(self))
            reply(error, hot)
        }
    }

    func release(reply: @escaping (String?) -> Void) {
        service.cancelHandover()
        service.queue.async { [self] in reply(service.restore()) }
    }

    func left() {
        service.cancelHandover()
        service.queue.async { [self] in service.clientLeft(ObjectIdentifier(self)) }
    }
}

final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    let service: FanService
    let allowedUID: uid_t
    init(service: FanService, allowedUID: uid_t) {
        self.service = service
        self.allowedUID = allowedUID
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == allowedUID else {
            log.error("refused connection from uid \(connection.effectiveUserIdentifier)")
            return false
        }
        let handler = ClientHandler(service: service)
        connection.exportedInterface = NSXPCInterface(with: FanHelperProtocol.self)
        connection.exportedObject = handler
        connection.invalidationHandler = { handler.left() }
        connection.interruptionHandler = { handler.left() }
        connection.resume()
        return true
    }
}

let arguments = CommandLine.arguments
guard geteuid() == 0, arguments.count == 3, arguments[1] == "--uid", let uid = uid_t(arguments[2]) else {
    FileHandle.standardError.write(Data("fanglassd is started by launchd as root: fanglassd --uid <uid>\n".utf8))
    exit(EX_USAGE)
}

do {
    let service = try FanService()
    let delegate = ListenerDelegate(service: service, allowedUID: uid)
    let listener = NSXPCListener(machServiceName: HelperInfo.label)
    listener.delegate = delegate

    signal(SIGTERM, SIG_IGN)
    let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
    term.setEventHandler {
        service.cancelHandover()
        service.queue.async {
            _ = service.restore()
            exit(0)
        }
    }
    term.resume()

    listener.resume()
    withExtendedLifetime((delegate, term)) { dispatchMain() }
} catch {
    log.error("could not start: \(String(describing: error), privacy: .public)")
    exit(1)
}
