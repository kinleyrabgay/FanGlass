import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if UserDefaults.standard.object(forKey: "openWindowAtLaunch") as? Bool ?? true { NSApp.activate() }
    }
    // Closing the window leaves the menu bar item running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main struct FanGlassApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: FanModel
    @AppStorage("menuBarText") private var menuBarText = MenuBarText.temperature
    private let opensWindow = UserDefaults.standard.object(forKey: "openWindowAtLaunch") as? Bool ?? true

    init() {
        let model = FanModel()
        _model = State(initialValue: model)
        HotKey.register { model.toggleFullBlast() }
    }

    private var menuText: String {
        switch menuBarText {
        case .none: return ""
        case .temperature: return degrees(model.hottest)
        case .speed: return model.reading?.fans.map(\.rpm).max().map { "\(Int($0)) RPM" } ?? "–"
        }
    }

    var body: some Scene {
        Window("FanGlass", id: "main") {
            MainWindow().environment(model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(opensWindow ? .presented : .suppressed)
        .restorationBehavior(.disabled)

        MenuBarExtra {
            MenuPanel().environment(model)
        } label: {
            Image(systemName: model.isControlling ? "fan.fill" : "fan")
            if !menuText.isEmpty { Text(menuText) }
        }
        .menuBarExtraStyle(.window)
    }
}
