import Foundation
import Testing
@testable import FanLogic

private let start = Date(timeIntervalSince1970: 0)
private func curve(_ points: [CurvePoint], autoBelow: Double? = nil) -> Preset {
    Preset(name: "t", symbol: "fan", mode: .curve(points), autoBelow: autoBelow)
}

@Test func curveInterpolatesAndClampsAtEnds() {
    let points: [CurvePoint] = [.init(80, 1), .init(60, 0)]
    #expect(Curve.speed(points, at: 40) == 0)
    #expect(Curve.speed(points, at: 70) == 0.5)
    #expect(Curve.speed(points, at: 99) == 1)
}

@Test func emptyCurveRunsAtFullSpeed() { #expect(Curve.speed([], at: 50) == 1) }

@Test func automaticAndFixedPresets() {
    var governor = Governor()
    #expect(governor.decide(preset: .automatic, celsius: 99, now: start) == nil)
    #expect(governor.decide(preset: .fullBlast, celsius: 30, now: start) == 1)
}

@Test func slowsDownGradually() {
    var governor = Governor()
    let preset = curve([.init(60, 0), .init(61, 1)])
    #expect(governor.decide(preset: preset, celsius: 90, now: start) == 1)
    let next = governor.decide(preset: preset, celsius: -500, now: start)!
    #expect(abs(next - (1 - Governor.maxStepDown)) < 0.0001)
}

@Test func autoBelowHasHysteresisAndMinimumTime() {
    var governor = Governor()
    let preset = curve([.init(60, 0.2)], autoBelow: 65)
    #expect(governor.decide(preset: preset, celsius: 66, now: start) == nil)
    #expect(governor.decide(preset: preset, celsius: 90, now: start) != nil)
    // Cold again, but too soon to hand back.
    #expect(governor.decide(preset: preset, celsius: -200, now: start + 10) != nil)
    #expect(governor.decide(preset: preset, celsius: -200, now: start + 40) == nil)
}

@Test func timeRuleCrossesMidnight() {
    let night = Rule.Condition.time(start: 22 * 60, end: 7 * 60)
    func at(_ m: Int) -> RuleContext { .init(runningApps: [], onCharger: true, minuteOfDay: m) }
    #expect(night.matches(at(23 * 60)))
    #expect(night.matches(at(60)))
    #expect(!night.matches(at(12 * 60)))
}

@Test func firstEnabledMatchingRuleWins() {
    let a = UUID(), b = UUID()
    var rules = [Rule(condition: .onCharger, presetID: a),
                 Rule(condition: .appRunning(bundleID: "x", name: "X"), presetID: b)]
    let context = RuleContext(runningApps: ["x"], onCharger: true, minuteOfDay: 0)
    #expect(rules.active(in: context)?.presetID == a)
    rules[0].isEnabled = false
    #expect(rules.active(in: context)?.presetID == b)
}
