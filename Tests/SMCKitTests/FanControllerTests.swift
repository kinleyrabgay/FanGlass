import Foundation
import Testing
@testable import SMCKit

/// Behaves like the M3 Pro fan hardware seen in real traces.
private final class FakeHardware: FanHardware {
    /// When macOS lets go after the unlock. Nil means never.
    var releaseDelay: TimeInterval? = 0.3
    /// How late an accepted mode change becomes visible.
    var modeLag: TimeInterval = 0.15
    private(set) var rejectedRepeats = 0
    private(set) var unlock: UInt8 = 0
    private(set) var targets: [Float] = [0, 0]
    private var modes: [UInt8] = [3, 3]
    private var pending: [(at: Date, fan: Int, mode: UInt8)] = []
    private var unlockedAt: Date?

    private func settle() {
        for change in pending where change.at <= Date() {
            // Manual mode starts with a target of 0 RPM.
            if change.mode == 1 { targets[change.fan] = 0 }
            modes[change.fan] = change.mode
        }
        pending.removeAll { $0.at <= Date() }
    }
    private func fan(_ key: String) -> Int { Int(String(key.dropFirst().first!))! }
    private func rejected(_ key: String) -> SMCError { .rejected(key: key, result: 0x82) }

    func mode(_ fan: Int) -> UInt8 { settle(); return modes[fan] }
    func exists(_ key: String) -> Bool { true }
    func uint8(_ key: String) throws -> UInt8 {
        switch key {
        case "FNum": return 2
        case "Ftst": return unlock
        default: return mode(fan(key))
        }
    }
    func float(_ key: String) throws -> Float {
        settle()
        switch key.suffix(2) {
        case "Mn": return 2317
        case "Mx": return 6800
        case "Tg": return targets[fan(key)]
        default: return 0
        }
    }
    func setFloat(_ key: String, _ value: Float) throws {
        guard mode(fan(key)) == 1 else { throw rejected(key) }
        targets[fan(key)] = value
    }
    func setUInt8(_ key: String, _ value: UInt8) throws {
        settle()
        if key == "Ftst" {
            unlock = value
            unlockedAt = value == 1 ? Date() : nil
            return
        }
        let i = fan(key)
        if value == 1 {
            if modes[i] == 1 || pending.contains(where: { $0.fan == i }) { rejectedRepeats += 1; throw rejected(key) }
            guard let unlockedAt, let releaseDelay, Date().timeIntervalSince(unlockedAt) >= releaseDelay else {
                throw rejected(key)
            }
        }
        pending.append((Date().addingTimeInterval(modeLag), i, value))
    }
}

@Test func takesBothFansDespiteLateAndRejectedModeChanges() throws {
    let hardware = FakeHardware()
    let start = Date()
    try FanController(smc: hardware).drive([0: 6800, 1: 9999], timeout: 5)
    #expect(hardware.mode(0) == 1 && hardware.mode(1) == 1)
    #expect(hardware.targets == [6800, 6800])
    #expect(hardware.rejectedRepeats > 0) // the quirk was really exercised
    #expect(Date().timeIntervalSince(start) < 1.5)
}

@Test func changingSpeedOnceInControlIsImmediate() throws {
    let hardware = FakeHardware()
    let fans = FanController(smc: hardware)
    try fans.drive([0: 3000, 1: 3000], timeout: 5)
    let start = Date()
    try fans.drive([0: 6800, 1: 6800], timeout: 5)
    #expect(hardware.targets == [6800, 6800])
    #expect(Date().timeIntervalSince(start) < 0.05)
}

@Test func reportsWhenMacOSNeverLetsGo() {
    let hardware = FakeHardware()
    hardware.releaseDelay = nil
    #expect(throws: FanError.notReleased) {
        try FanController(smc: hardware).drive([0: 3000, 1: 3000], timeout: 0.5)
    }
}

@Test func handoverCanBeCancelled() {
    let hardware = FakeHardware()
    hardware.releaseDelay = nil
    let start = Date()
    #expect(throws: FanError.cancelled) {
        try FanController(smc: hardware).drive([0: 3000], timeout: 5,
                                               isCancelled: { Date().timeIntervalSince(start) > 0.3 })
    }
    #expect(Date().timeIntervalSince(start) < 1)
}

@Test func restoreCatchesAModeChangeThatArrivesAfterCancelling() {
    let hardware = FakeHardware()
    hardware.releaseDelay = 0
    hardware.modeLag = 0.6
    let fans = FanController(smc: hardware)
    let start = Date()
    try? fans.drive([0: 3000, 1: 3000], timeout: 5, isCancelled: { Date().timeIntervalSince(start) > 0.3 })
    #expect(fans.restoreAll())
    Thread.sleep(forTimeInterval: 1)
    #expect(hardware.mode(0) == 0 && hardware.mode(1) == 0)
}

@Test func restoreGivesEverythingBack() throws {
    let hardware = FakeHardware()
    let fans = FanController(smc: hardware)
    try fans.drive([0: 3000, 1: 3000], timeout: 5)
    #expect(fans.restoreAll())
    #expect(hardware.mode(0) == 0 && hardware.mode(1) == 0 && hardware.unlock == 0)
}
