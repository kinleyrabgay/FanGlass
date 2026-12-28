import Foundation

public struct CurvePoint: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var celsius: Double
    /// 0 = the fan's minimum RPM, 1 = its maximum.
    public var speed: Double
    public init(_ celsius: Double, _ speed: Double) {
        self.celsius = celsius
        self.speed = speed
    }
}

public struct Preset: Codable, Equatable, Identifiable, Sendable {
    public enum Mode: Codable, Equatable, Sendable {
        case automatic
        case fixed(Double)
        case curve([CurvePoint])
    }
    public var id: UUID
    public var name: String
    public var symbol: String
    public var mode: Mode
    /// Below this temperature macOS runs the fans, so they can stop completely.
    public var autoBelow: Double?

    public init(id: UUID = UUID(), name: String, symbol: String, mode: Mode, autoBelow: Double? = nil) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.mode = mode
        self.autoBelow = autoBelow
    }

    public static let automatic = Preset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        name: "Auto", symbol: "apple.logo", mode: .automatic)
    public static let fullBlast = Preset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
        name: "Full Blast", symbol: "wind", mode: .fixed(1))

    public var isLocked: Bool { id == Self.automatic.id || id == Self.fullBlast.id }

    public static let defaults: [Preset] = [
        .automatic,
        Preset(name: "Quiet", symbol: "leaf",
               mode: .curve([.init(60, 0), .init(80, 0.15), .init(92, 0.5), .init(100, 1)]), autoBelow: 65),
        Preset(name: "Balanced", symbol: "circle.lefthalf.filled",
               mode: .curve([.init(50, 0), .init(70, 0.25), .init(85, 0.65), .init(95, 1)]), autoBelow: 50),
        .fullBlast,
    ]
}

public enum Curve {
    public static func speed(_ points: [CurvePoint], at celsius: Double) -> Double {
        let sorted = points.sorted { $0.celsius < $1.celsius }
        // An empty curve must never mean "slow".
        guard let first = sorted.first, let last = sorted.last else { return 1 }
        if celsius <= first.celsius { return first.speed }
        if celsius >= last.celsius { return last.speed }
        for (a, b) in zip(sorted, sorted.dropFirst()) where celsius <= b.celsius {
            let span = b.celsius - a.celsius
            return span <= 0 ? b.speed : a.speed + (b.speed - a.speed) * (celsius - a.celsius) / span
        }
        return last.speed
    }
}

/// Turns a preset and temperature readings into a steady fan speed.
/// Speeds up at once, slows down gradually, and avoids flapping around `autoBelow`.
public struct Governor: Sendable {
    public static let hysteresis = 3.0
    public static let maxStepDown = 0.03
    public static let minimumManualTime: TimeInterval = 30

    private var presetID: UUID?
    private var smoothed: Double?
    private var output: Double?
    private var engagedAt: Date?

    public init() {}

    /// Returns nil when macOS should run the fans.
    public mutating func decide(preset: Preset, celsius: Double, now: Date) -> Double? {
        if presetID != preset.id {
            presetID = preset.id
            output = nil
            engagedAt = nil
            smoothed = nil
        }
        let weight = celsius > (smoothed ?? celsius) ? 0.5 : 0.25
        let temp = smoothed.map { $0 + (celsius - $0) * weight } ?? celsius
        smoothed = temp

        switch preset.mode {
        case .automatic:
            return nil
        case .fixed(let speed):
            return min(max(speed, 0), 1)
        case .curve(let points):
            if let limit = preset.autoBelow {
                if let since = engagedAt {
                    if temp < limit - Self.hysteresis,
                       now.timeIntervalSince(since) >= Self.minimumManualTime {
                        engagedAt = nil
                        output = nil
                        return nil
                    }
                } else if temp < limit + Self.hysteresis {
                    return nil
                }
            }
            if engagedAt == nil { engagedAt = now }
            let wanted = min(max(Curve.speed(points, at: temp), 0), 1)
            let next = output.map { max(wanted, $0 - Self.maxStepDown) } ?? wanted
            output = next
            return next
        }
    }
}
