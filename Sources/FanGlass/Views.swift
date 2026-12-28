import AppKit
import FanLogic
import SwiftUI
import UniformTypeIdentifiers

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

struct Temperature: View {
    @Environment(FanModel.self) private var model
    let size: CGFloat
    var body: some View {
        Text(degrees(model.hottest))
            .font(.system(size: size, weight: .light, design: .rounded)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(heatColor(model.hottest ?? 0))
            .accessibilityLabel("Hottest chip temperature \(degrees(model.hottest))")
    }
}

struct MenuPanel: View {
    @Environment(FanModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 16) {
                HStack(spacing: 16) {
                    Temperature(size: 68)
                    Spacer(minLength: 0)
                    ForEach(model.reading?.fans ?? []) { FanDial(fan: $0, size: 62) }
                }
                StatusBanner()
                PresetPicker()
                HStack {
                    Button("Open FanGlass") {
                        openWindow(id: "main")
                        NSApp.activate()
                    }
                    Spacer()
                    Button("Quit FanGlass", systemImage: "power") { NSApp.terminate(nil) }
                        .labelStyle(.iconOnly).buttonBorderShape(.circle).help("Quit FanGlass")
                }
                .buttonStyle(.glass).controlSize(.large)
            }
        }
        .padding(16)
        .frame(width: 330)
    }
}

struct MainWindow: View {
    enum Page: String, CaseIterable, Identifiable {
        case fans = "Fans", presets = "Presets", rules = "Rules", settings = "Settings"
        var id: Self { self }
    }
    @Environment(FanModel.self) private var model
    @State private var page = Page.fans

    var body: some View {
        VStack(spacing: 14) {
            StatusBanner()
            switch page {
            case .fans: FansPage()
            case .presets: PresetsPage()
            case .rules: RulesPage()
            case .settings: SettingsPage()
            }
        }
        .padding(.top, 6).padding([.horizontal, .bottom], 16)
        // The window hugs this content, so no page leaves empty space below.
        .frame(width: 640)
        .fixedSize(horizontal: false, vertical: true)
        .windowResizeAnchor(.top)
        .animation(.smooth(duration: 0.3), value: model.helperState)
        .animation(.smooth(duration: 0.3), value: model.conflict)
        .animation(.smooth(duration: 0.3), value: model.rules.count)
        .containerBackground(.ultraThinMaterial, for: .window)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar(removing: .title)
        .toolbar {
            // In the toolbar, macOS draws this as a Liquid Glass tab bar.
            ToolbarItem(placement: .principal) {
                Picker("Page", selection: $page.animation(.smooth(duration: 0.3))) {
                    ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
    }
}

/// Laid out like the Mac itself: left fan, chip, right fan.
struct FansPage: View {
    @Environment(FanModel.self) private var model
    var body: some View {
        let fans = model.reading?.fans ?? []
        VStack(spacing: 14) {
            HStack(spacing: 0) {
                if let left = fans.first { FanDial(fan: left).frame(maxWidth: .infinity) }
                Temperature(size: 108).frame(width: 236)
                ForEach(fans.dropFirst()) { FanDial(fan: $0).frame(maxWidth: .infinity) }
            }
            .padding(.top, 6).padding(.bottom, 8)
            GlassEffectContainer(spacing: 8) { PresetPicker() }
            Card { HistoryChart().frame(height: 160) }
        }
    }
}

struct PresetsPage: View {
    @Environment(FanModel.self) private var model
    @State private var editing: UUID?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                ScrollView {
                    VStack(spacing: 2) { ForEach(model.presets) { row($0) } }
                }
                .scrollIndicators(.never)
                Button("New", systemImage: "plus") { editing = model.addPreset().id }
                    .buttonStyle(.glass).controlSize(.large)
            }
            .frame(width: 160)

            if let preset = model.presets.first(where: { $0.id == editing }) {
                PresetEditor(preset: binding(preset)) { editing = $0 }
            }
        }
        .frame(height: 440)
        .onAppear { if editing == nil { editing = model.activePreset.id } }
    }

    private func row(_ preset: Preset) -> some View {
        let isSelected = editing == preset.id
        return Button { editing = preset.id } label: {
            HStack {
                Label(preset.name, systemImage: preset.symbol).lineLimit(1)
                Spacer(minLength: 0)
                if model.activePreset.id == preset.id {
                    Circle().fill(.tint).frame(width: 6, height: 6).accessibilityLabel("Active")
                }
            }
            .padding(.horizontal, 12).frame(height: 34)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(isSelected ? .regular.interactive() : .identity, in: .capsule)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // Looked up by id, so a deleted preset cannot leave a stale index behind.
    private func binding(_ fallback: Preset) -> Binding<Preset> {
        Binding(
            get: { model.presets.first { $0.id == fallback.id } ?? fallback },
            set: { new in
                if let i = model.presets.firstIndex(where: { $0.id == new.id }) { model.presets[i] = new }
            })
    }
}

struct PresetEditor: View {
    @Environment(FanModel.self) private var model
    @Binding var preset: Preset
    let show: (UUID) -> Void
    private let symbols = ["fan", "leaf", "circle.lefthalf.filled", "hammer", "gamecontroller", "moon",
                           "video", "bolt", "snowflake", "flame", "music.note", "briefcase"]

    private var isCurve: Binding<Bool> {
        Binding(get: { if case .curve = preset.mode { true } else { false } },
                set: { new in
                    guard new != self.isCurve.wrappedValue else { return }
                    preset.mode = new ? .curve([.init(50, 0), .init(75, 0.4), .init(95, 1)]) : .fixed(0.4)
                })
    }

    var body: some View {
        Card {
            header
            if preset.isLocked {
                ContentUnavailableView(
                    preset.name, systemImage: preset.symbol,
                    description: Text(preset.mode == .automatic
                        ? "macOS runs the fans and stops them when your Mac is cool."
                        : "Both fans at maximum. Press ⌃⌥⌘F anywhere to toggle."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GlassSegments(options: [("Curve", true), ("Constant", false)], selection: isCurve)
                switch preset.mode {
                case .curve(let points):
                    CurveEditor(points: Binding(get: { points }, set: { preset.mode = .curve($0) }),
                                current: model.hottest)
                        .frame(minHeight: 190)
                        .help("Drag points. Double-click to add one, right-click to delete one.")
                    coolRow
                case .fixed(let speed):
                    VStack(spacing: 18) {
                        Text(rpmText(speed))
                            .font(.system(size: 40, weight: .light, design: .rounded)).monospacedDigit()
                        Slider(value: Binding(get: { speed }, set: { preset.mode = .fixed($0) }), in: 0...1) {
                            Text("Fan speed")
                        }
                        .labelsHidden()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .automatic:
                    EmptyView()
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if preset.isLocked {
                Text(preset.name).font(.title3.weight(.semibold))
            } else {
                Menu {
                    Picker("Icon", selection: $preset.symbol) {
                        ForEach(symbols, id: \.self) { Image(systemName: $0).tag($0) }
                    }
                    .pickerStyle(.palette)
                } label: { Image(systemName: preset.symbol) }
                .menuStyle(.button).menuIndicator(.hidden)
                .buttonStyle(.glass).buttonBorderShape(.circle).fixedSize().help("Change icon")
                TextField("Name", text: $preset.name)
                    .textFieldStyle(.plain).font(.title3.weight(.semibold))
            }
            Spacer(minLength: 0)
            if preset.mode != .automatic {
                Menu("More", systemImage: "ellipsis") {
                    Button("Duplicate") { show(model.addPreset(copying: preset).id) }
                    if !preset.isLocked {
                        Button("Delete", role: .destructive) {
                            model.delete(preset)
                            show(Preset.automatic.id)
                        }
                    }
                }
                .labelStyle(.iconOnly).menuStyle(.button).menuIndicator(.hidden)
                .buttonStyle(.glass).buttonBorderShape(.circle).fixedSize()
            }
            let isActive = model.activePreset.id == preset.id
            Button(isActive ? "Active" : "Use") { model.select(preset) }
                .buttonStyle(.glassProminent).buttonBorderShape(.capsule).disabled(isActive)
        }
        .controlSize(.large)
    }

    private var coolRow: some View {
        HStack(spacing: 12) {
            Text(preset.autoBelow.map { "Let macOS stop fans below \(Int($0))°" } ?? "Let macOS stop fans when cool")
                .font(.callout).monospacedDigit().fixedSize()
            if let limit = preset.autoBelow {
                Slider(value: Binding(get: { limit }, set: { preset.autoBelow = $0.rounded() }), in: 40...80) {
                    Text("Temperature")
                }
                .labelsHidden()
            } else {
                Spacer(minLength: 0)
            }
            Toggle("Let macOS stop fans when cool",
                   isOn: Binding(get: { preset.autoBelow != nil }, set: { preset.autoBelow = $0 ? 60 : nil }))
                .labelsHidden().toggleStyle(.switch)
        }
        .frame(height: 28)
    }

    private func rpmText(_ speed: Double) -> String {
        guard let fan = model.reading?.fans.first else { return "\(Int(speed * 100))%" }
        return "\(Int(fan.min + (fan.max - fan.min) * speed).formatted()) RPM"
    }
}

struct RulesPage: View {
    @Environment(FanModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if model.rules.isEmpty {
            ContentUnavailableView {
                Label("No Rules", systemImage: "wand.and.stars")
            } description: {
                Text("Switch presets by app, power source or time of day.")
            } actions: { addMenu }
            .frame(maxWidth: .infinity).frame(height: 240)
        } else {
            Card {
                List {
                    ForEach($model.rules) { $rule in
                        row($rule).listRowSeparator(.hidden).listRowInsets(.init(top: 5, leading: 0, bottom: 5, trailing: 0))
                    }
                    .onMove { model.rules.move(fromOffsets: $0, toOffset: $1) }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .frame(height: CGFloat(min(model.rules.count, 8)) * 36)
                HStack {
                    Text("First match wins. Drag to reorder.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    addMenu
                }
            }
        }
    }

    private func row(_ rule: Binding<Rule>) -> some View {
        HStack(spacing: 10) {
            Toggle("Enabled", isOn: rule.isEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
            RuleCondition(condition: rule.condition)
            Spacer(minLength: 0)
            if model.activeRule?.id == rule.wrappedValue.id {
                Circle().fill(.tint).frame(width: 6, height: 6).help("Matches now").accessibilityLabel("Matches now")
            }
            Picker("Preset", selection: rule.presetID) {
                ForEach(model.presets) { Text($0.name).tag($0.id) }
            }
            .labelsHidden().frame(width: 130).buttonStyle(.glass).buttonBorderShape(.capsule)
            Button("Delete Rule", systemImage: "xmark") { model.rules.removeAll { $0.id == rule.wrappedValue.id } }
                .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
        }
        .opacity(rule.wrappedValue.isEnabled ? 1 : 0.5)
    }

    private var addMenu: some View {
        Menu("Add Rule", systemImage: "plus") {
            Button("When an App Is Running…", action: addApp)
            Button("On Charger") { add(.onCharger) }
            Button("On Battery") { add(.onBattery) }
            Button("Time of Day") { add(.time(start: 22 * 60, end: 7 * 60)) }
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.glass).controlSize(.large).fixedSize()
    }

    private func add(_ condition: Rule.Condition) {
        let preset = model.presets.first { !$0.isLocked } ?? .automatic
        model.rules.append(Rule(condition: condition, presetID: preset.id))
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        add(.appRunning(bundleID: id, name: url.deletingPathExtension().lastPathComponent))
    }
}

struct RuleCondition: View {
    @Binding var condition: Rule.Condition
    var body: some View {
        switch condition {
        case .appRunning(_, let name): Label("\(name) is running", systemImage: "app").labelStyle(.titleAndIcon)
        case .onCharger: Label("On charger", systemImage: "powerplug").labelStyle(.titleAndIcon)
        case .onBattery: Label("On battery", systemImage: "battery.50percent").labelStyle(.titleAndIcon)
        case .time(let start, let end):
            Label("From", systemImage: "clock").labelStyle(.titleAndIcon)
            picker(start) { condition = .time(start: $0, end: end) }
            Text("to")
            picker(end) { condition = .time(start: start, end: $0) }
        }
    }
    private func picker(_ minutes: Int, _ set: @escaping (Int) -> Void) -> some View {
        let calendar = Calendar.current
        return DatePicker("Time", selection: Binding(
            get: { calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() },
            set: { set(calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0)) }
        ), displayedComponents: .hourAndMinute).labelsHidden()
    }
}

/// What the menu bar item shows next to the fan icon.
enum MenuBarText: String, CaseIterable {
    case none = "Icon Only", temperature = "Temperature", speed = "Fan Speed"
}

struct SettingsPage: View {
    @Environment(FanModel.self) private var model
    @AppStorage("menuBarText") private var menuBarText = MenuBarText.temperature
    @AppStorage("openWindowAtLaunch") private var openWindowAtLaunch = true

    var body: some View {
        @Bindable var model = model
        Card {
            row("Launch at login") { toggle("Launch at login", $model.launchesAtLogin) }
            row("Open window at launch") { toggle("Open window at launch", $openWindowAtLaunch) }
            row("Menu bar") {
                Picker("Menu bar", selection: $menuBarText) {
                    ForEach(MenuBarText.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().fixedSize().buttonStyle(.glass).buttonBorderShape(.capsule)
            }
            row("Toggle Full Blast") { Text("⌃⌥⌘F").foregroundStyle(.secondary) }
        }
        if model.helperState == .ready {
            Card {
                row("Fan helper") {
                    Button("Remove…") { model.uninstallHelper() }
                        .buttonStyle(.glass).buttonBorderShape(.capsule).disabled(model.isInstalling)
                }
            }
        }
        Text("Fans return to macOS when FanGlass quits, and run at maximum from 100° until the chip cools to 90°.")
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch)
    }
    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack { Text(title); Spacer(); control() }.frame(minHeight: 28)
    }
}
