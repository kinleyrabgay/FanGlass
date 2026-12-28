import AppKit
import FanLogic
import HelperProtocol
import IOKit.ps
import Observation
import ServiceManagement

@MainActor @Observable final class FanModel {
    enum HelperState { case checking, missing, outdated, ready }
    struct HistoryPoint: Identifiable { let id: Date; let cpu, gpu: Double? }

    var presets: [Preset] { didSet { save(presets, "presets") } }
    var rules: [Rule] { didSet { save(rules, "rules") } }
    private(set) var selectedID: UUID { didSet { save(selectedID, "selected") } }
    private(set) var reading: Reading?
    private(set) var history: [HistoryPoint] = []
    /// Lightly smoothed for display. Fan control uses the raw readings.
    private(set) var cpu: Double?
    private(set) var gpu: Double?
    var hottest: Double? { [cpu, gpu].compactMap { $0 }.max() }
    private(set) var helperState = HelperState.checking
    private(set) var isInstalling = false
    private(set) var activeRule: Rule?
    private(set) var isControlling = false
    /// The speeds being asked for, known before the fans react. Nil while macOS is in charge.
    private(set) var targets: [Double]?
    private(set) var isOverheated = false
    private(set) var conflict = false
    var problem: String?

    private var overriddenRule: UUID?
    private var beforeBlast: UUID?
    private var governor = Governor()
    private var isAsleep = false
    private let sampler = Sampler()
    private let helper = HelperClient()

    init() {
        let stored: [Preset] = Self.load("presets") ?? Preset.defaults
        presets = stored
        rules = Self.load("rules") ?? []
        let id: UUID? = Self.load("selected")
        selectedID = stored.contains { $0.id == id } ? id! : Preset.automatic.id
        // Default presets get their ids on first launch; keep them so the selection and rules stay valid.
        save(stored, "presets")

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setAsleep(true) }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setAsleep(false) }
        }
        Task { [weak self] in
            while let self {
                await self.tick()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    // MARK: Presets

    var activePreset: Preset {
        let id = activeRule.flatMap { $0.id == overriddenRule ? nil : $0.presetID } ?? selectedID
        return presets.first { $0.id == id } ?? .automatic
    }
    var isRuleInCharge: Bool { activeRule != nil && activeRule?.id != overriddenRule }

    /// A manual choice wins over the current rule until a different rule matches.
    func select(_ preset: Preset) {
        selectedID = preset.id
        overriddenRule = activeRule?.id
        problem = nil
        requestControl()
        followFans()
    }

    private var followTask: Task<Void, Never>?
    /// Reads the fans often for a while, so the display keeps up with a change.
    private func followFans() {
        followTask?.cancel()
        followTask = Task { [weak self] in
            let end = Date().addingTimeInterval(12)
            while let self, !Task.isCancelled, Date() < end {
                if let fans = try? await self.sampler.fanReadings(), !fans.isEmpty { self.reading?.fans = fans }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    func toggleFullBlast() {
        if activePreset.id == Preset.fullBlast.id {
            select(presets.first { $0.id == beforeBlast } ?? .automatic)
        } else {
            beforeBlast = activePreset.id
            select(.fullBlast)
        }
    }

    func addPreset(copying source: Preset? = nil) -> Preset {
        var new = source ?? Preset(name: "New Preset", symbol: "fan",
                                   mode: .curve([.init(50, 0), .init(75, 0.4), .init(95, 1)]))
        new.id = UUID()
        if let source { new.name = "\(source.name) copy" }
        presets.append(new)
        return new
    }

    func delete(_ preset: Preset) {
        guard !preset.isLocked else { return }
        rules.removeAll { $0.presetID == preset.id }
        presets.removeAll { $0.id == preset.id }
        if selectedID == preset.id { selectedID = Preset.automatic.id }
    }

    // MARK: Helper

    func installHelper() {
        isInstalling = true
        problem = nil
        Task {
            do {
                helper.disconnect()
                try await HelperInstaller.install()
            } catch { problem = error.localizedDescription }
            await checkHelper()
            isInstalling = false
        }
    }

    func uninstallHelper() {
        isInstalling = true
        Task {
            do {
                try await HelperInstaller.uninstall()
                helper.disconnect()
            } catch { problem = error.localizedDescription }
            await checkHelper()
            isInstalling = false
        }
    }

    private func checkHelper() async {
        do {
            helperState = try await helper.version() == HelperInfo.version ? .ready : .outdated
        } catch { helperState = .missing }
        if helperState != .ready { isControlling = false }
    }

    // MARK: Loop

    private func tick() async {
        do {
            let new = try await sampler.sample()
            reading = new
            cpu = Self.smooth(cpu, new.cpu)
            gpu = Self.smooth(gpu, new.gpu)
            history.append(.init(id: new.date, cpu: cpu, gpu: gpu))
            history.removeAll { $0.id < new.date.addingTimeInterval(-600) }
        } catch {
            reading = nil
            problem = "Cannot read sensors: \(error)"
        }
        updateRule()
        conflict = !NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.crystalidea.macsfancontrol").isEmpty
        if helperState != .ready && !isInstalling { await checkHelper() }
        // Not awaited: macOS can take seconds to hand over, and readings must keep flowing.
        requestControl()
    }

    private static func smooth(_ old: Double?, _ new: Double?) -> Double? {
        guard let old, let new else { return new }
        return old + (new - old) * 0.4
    }

    private var isBusy = false
    private var needsAnotherPass = false

    /// One request at a time. A change made meanwhile is applied right after, not on the next tick.
    private func requestControl() {
        guard !isBusy else {
            needsAnotherPass = true
            // Auto must not wait for a handover that is still under way; this cancels it.
            if activePreset.mode == .automatic && targets != nil {
                targets = nil
                Task { try? await helper.release() }
            }
            return
        }
        isBusy = true
        Task {
            repeat {
                needsAnotherPass = false
                await control()
            } while needsAnotherPass
            isBusy = false
        }
    }

    private func control() async {
        guard helperState == .ready, !isInstalling else { targets = nil; return }
        var rpms: [Double]?
        if !conflict, !isAsleep, let reading, !reading.fans.isEmpty, let hot = reading.hottest,
           let speed = governor.decide(preset: activePreset, celsius: hot, now: Date()) {
            rpms = reading.fans.map { (($0.min + ($0.max - $0.min) * speed) / 25).rounded() * 25 }
        }
        if targets != rpms { targets = rpms }
        do {
            if let rpms {
                isOverheated = try await helper.apply(rpms)
                isControlling = true
                problem = nil
            } else if isControlling {
                try await helper.release()
                isControlling = false
                isOverheated = false
                problem = nil
            }
        } catch {
            isControlling = false
            isOverheated = false
            targets = nil
            if activePreset.mode != .automatic { problem = error.localizedDescription }
            await checkHelper()
        }
    }

    private func setAsleep(_ asleep: Bool) {
        isAsleep = asleep
        // Dropping the connection makes the helper restore the fans at once.
        if asleep { helper.disconnect(); isControlling = false; targets = nil }
    }

    private func updateRule() {
        guard !rules.isEmpty else {
            overriddenRule = nil
            if activeRule != nil { activeRule = nil }
            return
        }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let context = RuleContext(
            runningApps: Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)),
            onCharger: Self.onCharger(),
            minuteOfDay: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        let next = rules.active(in: context)
        if next?.id != overriddenRule { overriddenRule = nil }
        activeRule = next
    }

    private static func onCharger() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return true }
        return type as String == kIOPSACPowerValue
    }

    // MARK: Login item and storage

    var launchesAtLogin: Bool {
        get { access(keyPath: \.launchesAtLogin); return SMAppService.mainApp.status == .enabled }
        set {
            withMutation(keyPath: \.launchesAtLogin) {
                do {
                    if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch { problem = "Login item: \(error.localizedDescription)" }
            }
        }
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
