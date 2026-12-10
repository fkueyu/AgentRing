// StatusItemController.swift — the menu-bar item, drawn natively.
//
// SwiftUI's MenuBarExtra pads its label on both sides. On macOS 26 that left
// the AgentRing item visibly wider than every neighbouring icon, and menu-bar
// managers such as Thaw showed it as an oversized placeholder instead of the
// ring. A plain NSStatusItem with one 18 pt template image keeps the item the
// same size and shape as the other apps in the bar, and gives the menu full
// AppKit control over the layout.

import AppKit
import Combine

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let item: NSStatusItem
    private let menu = NSMenu()
    private let model: AgentRingModel
    private var cancellables: Set<AnyCancellable> = []

    init(model: AgentRingModel) {
        self.model = model
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = item.button {
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel("AgentRing")
        }
        menu.delegate = self
        item.menu = menu

        // objectWillChange fires before the new values are stored; hopping to
        // the next run-loop turn reads the settled state.
        model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        refresh()
    }

    // MARK: - Icon

    private func refresh() {
        guard let button = item.button else { return }
        let image = MenuBarIcon.statusImage(
            active: model.activeCount,
            waiting: model.waitingCount,
            errors: model.errorCount
        ) ?? NSImage(systemSymbolName: "circle.dotted", accessibilityDescription: "AgentRing")
        guard let image else { return }
        button.image = image
        // A variable-length item lets AppKit reserve about 9 pt of air on each
        // side, which made the ring alone a 36 pt slot — wider than every
        // neighbour. Sizing the item to the artwork plus the normal status-bar
        // inset keeps the ring and its count at the same footprint as other
        // apps' icons.
        item.length = (image.size.width + Self.itemInset).rounded()
        button.toolTip = tooltip()
    }

    /// The padding AppKit normally leaves around a status-item image.
    private static let itemInset: CGFloat = 6

    private func tooltip() -> String {
        if !model.connected {
            return L10n.text("本地服务未连接")
        }
        var parts = [L10n.activeSessions(model.activeCount)]
        if model.waitingCount > 0 {
            parts.append(L10n.waitingApprovals(model.waitingCount, long: true))
        }
        if model.errorCount > 0 {
            parts.append(L10n.errors(model.errorCount, long: true))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuild()
    }

    private func rebuild() {
        menu.removeAllItems()

        menu.addItem(action(
            L10n.text("设置…"),
            symbol: "gearshape",
            action: #selector(openSettings)
        ).shortcut(","))

        menu.addItem(.separator())

        if model.waitingCount > 0 {
            menu.addItem(notice(
                L10n.waitingApprovals(model.waitingCount, long: true),
                symbol: "hand.raised.fill"
            ))
        }
        if model.errorCount > 0 {
            menu.addItem(notice(
                L10n.errors(model.errorCount, long: true),
                symbol: "exclamationmark.triangle.fill"
            ))
        }
        if model.connected && !model.ringConnected {
            menu.addItem(notice(L10n.text("灯环未连接"), symbol: "bolt.slash.fill"))
        }

        if model.agents.isEmpty {
            menu.addItem(notice(L10n.text("没有 agent 会话"), symbol: nil))
        } else {
            for agent in model.agents.prefix(5) {
                menu.addItem(notice(
                    "\(agent.label) · \(Theme.stateLabel(agent.state))",
                    symbol: Theme.stateSymbol(agent.state)
                ))
            }
        }

        menu.addItem(.separator())
        menu.addItem(action(
            L10n.text("重启服务"),
            symbol: "arrow.clockwise",
            action: #selector(restartService)
        ))
        menu.addItem(.separator())

        let quit = action(L10n.text("退出 AgentRing"), symbol: nil, action: #selector(quit))
        quit.keyEquivalent = "q"
        quit.keyEquivalentModifierMask = .command
        menu.addItem(quit)
    }

    private func action(_ title: String, symbol: String?, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        if let symbol {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        return item
    }

    private func notice(_ title: String, symbol: String?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        if let symbol {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        return item
    }

    // MARK: - Commands

    @objc private func openSettings() {
        openSettingsWindow()
    }

    /// Shows the settings window, whether the command came from the menu, the
    /// app icon, or the launch-time testing hook.
    func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        // The settings window lives in a SwiftUI Window scene. Sending the
        // standard action creates it, but this process has no visible window at
        // that moment, so AppKit brings it in behind everything; ordering it
        // front on the next turns makes it actually appear.
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        revealSettings(after: 0.2)
    }

    /// Order the settings window front, retrying once in case SwiftUI has not
    /// built it yet.
    private func revealSettings(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            guard let window = NSApp.windows.first(where: { $0.title == SettingsWindow.title }) else {
                if delay < 0.8 { self.revealSettings(after: delay + 0.2) }
                return
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func restartService() {
        model.restartService()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

private extension NSMenuItem {
    func shortcut(_ key: String) -> NSMenuItem {
        keyEquivalent = key
        keyEquivalentModifierMask = .command
        return self
    }
}
