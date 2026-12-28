import Foundation

public struct Rule: Codable, Equatable, Identifiable, Sendable {
    public enum Condition: Codable, Equatable, Sendable {
        case appRunning(bundleID: String, name: String)
        case onCharger
        case onBattery
        /// Minutes after midnight. Ranges may cross midnight.
        case time(start: Int, end: Int)
    }
    public var id = UUID()
    public var isEnabled = true
    public var condition: Condition
    public var presetID: UUID
    public init(condition: Condition, presetID: UUID) {
        self.condition = condition
        self.presetID = presetID
    }
}

public struct RuleContext: Sendable {
    public var runningApps: Set<String>
    public var onCharger: Bool
    public var minuteOfDay: Int
    public init(runningApps: Set<String>, onCharger: Bool, minuteOfDay: Int) {
        self.runningApps = runningApps
        self.onCharger = onCharger
        self.minuteOfDay = minuteOfDay
    }
}

extension Rule.Condition {
    public func matches(_ context: RuleContext) -> Bool {
        switch self {
        case .appRunning(let id, _): return context.runningApps.contains(id)
        case .onCharger: return context.onCharger
        case .onBattery: return !context.onCharger
        case .time(let start, let end):
            let now = context.minuteOfDay
            return start <= end ? (start..<end).contains(now) : now >= start || now < end
        }
    }
}

extension Array where Element == Rule {
    /// The first enabled rule that matches wins.
    public func active(in context: RuleContext) -> Rule? {
        first { $0.isEnabled && $0.condition.matches(context) }
    }
}
