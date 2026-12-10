// AgentRingApp.swift — menu-bar scene, settings window and app delegate.

import SwiftUI

/// The settings window's title doubles as its identity for the lighting page,
/// which must drop a service preview when the window goes away.
enum SettingsWindow {
    static let title = "AgentRing 设置"
}

@main
struct AgentRingApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AgentRingModel.shared
    @AppStorage("appLanguage") private var appLanguage = AppLanguage.system.rawValue

    private var locale: Locale {
        if let raw = ProcessInfo.processInfo.environment["AGENTRING_LANGUAGE"],
           let language = AppLanguage(rawValue: raw) {
            return language.locale
        }
        return (AppLanguage(rawValue: appLanguage) ?? .system).locale
    }

    var body: some Scene {
        // The only window is the settings window: status lives in the menu bar,
        // the ring preview lives here. A plain Window scene (rather than the
        // Settings scene) keeps a stable window title, because SwiftUI's
        // Settings scene rewrites it with the selected tab's name.
        Window(SettingsWindow.title, id: "settings") {
            SettingsView()
                .environmentObject(model)
                .environment(\.locale, locale)
        }
        .defaultSize(width: 920, height: 680)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                SettingsCommand()
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The status item is created here, not by a SwiftUI scene: a plain
    /// NSStatusItem keeps the ring the same size as every other menu-bar icon
    /// (see StatusItemController).
    private var statusItem: StatusItemController?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Must be set before SwiftUI builds the scenes; otherwise a Window
        // scene in an LSUIElement app can end up background-only.
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Closing the settings window must not end the menu-bar app.
        false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = StatusItemController(model: .shared)

        // The HTTP API and the TCP frame stream live in this process. Start
        // them before any view starts polling; no launchd job or Node process.
        Task {
            do {
                try await AgentRingService.shared.start()
            } catch {
                NSLog("AgentRing service failed to start: \(error.localizedDescription)")
            }
        }

        // Follow the system appearance (HIG). A dev-only override exists so the
        // UI can be reviewed in both modes.
        if let forced = ProcessInfo.processInfo.environment["AGENTRING_APPEARANCE"] {
            NSApp.appearance = NSAppearance(named: forced == "dark" ? .darkAqua : .aqua)
        }

        // SwiftUI's Settings scene can come up on its own at launch. This app is
        // a menu-bar utility: no window until the user asks for one.
        if ProcessInfo.processInfo.environment["AGENTRING_OPEN_SETTINGS"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.statusItem?.openSettingsWindow()
            }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                for window in NSApp.windows where window.isVisible {
                    window.orderOut(nil)
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Task { await AgentRingService.shared.stop() }
    }
}

struct SettingsCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("设置…") {
            openWindow(id: "settings")
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut(",", modifiers: .command)
    }
}
