import Foundation
import SMCKit

struct FanReading: Identifiable, Equatable, Sendable {
    let id: Int
    let rpm, min, max: Double
    var name: String { id == 0 ? "Left" : id == 1 ? "Right" : "Fan \(id + 1)" }
}

struct Reading: Sendable {
    var date: Date
    var fans: [FanReading]
    var cpu, gpu: Double?
    var hottest: Double? { [cpu, gpu].compactMap { $0 }.max() }
}

/// Reads the SMC off the main thread. Needs no privileges.
actor Sampler {
    private var fans: FanController?
    private var sensors: DieSensors?

    /// Just the fans, cheap enough to poll quickly while they change speed.
    func fanReadings() throws -> [FanReading] {
        guard let fans else { return [] }
        return try Self.read(fans)
    }

    private static func read(_ fans: FanController) throws -> [FanReading] {
        try (0..<fans.fanCount()).map {
            let s = try fans.state($0)
            return FanReading(id: $0, rpm: Double(s.rpm), min: Double(s.min), max: Double(s.max))
        }
    }

    func sample() throws -> Reading {
        if fans == nil {
            let smc = try SMC()
            sensors = try DieSensors(smc: smc)
            fans = FanController(smc: smc)
        }
        guard let fans, let sensors else { throw SMCError.serviceNotFound }
        let dies = sensors.readings()
        func peak(_ isGPU: Bool) -> Double? {
            dies.filter { $0.key.hasPrefix("Tg") == isGPU }.map { Double($0.celsius) }.max()
        }
        return Reading(
            date: Date(),
            fans: try Self.read(fans),
            cpu: peak(false), gpu: peak(true))
    }
}
