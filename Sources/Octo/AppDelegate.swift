import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences = Preferences()
    let monitor = Monitor()
    private let alerts = AlertCenter()
    private(set) var statusItem: StatusItemController!
    private(set) var panel: PanelController!
    private(set) var settings: SettingsController!
    private var hotKey: UInt32?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = StatusItemController(monitor: monitor, config: preferences.bar)
        settings = SettingsController(monitor: monitor, preferences: preferences)
        let state = PanelState(selected: preferences.lastMetric)
        panel = PanelController(monitor: monitor, state: state)

        state.openSettings = { [weak self] in
            self?.panel.close()
            self?.settings.show()
        }
        statusItem.onOpen = { [weak self] metric in
            guard let self else { return }
            panel.toggle(metric, from: statusItem.button)
        }
        statusItem.menu = { [weak self] in self?.makeMenu() ?? NSMenu() }
        panel.onVisibilityChange = { [weak self] isOpen in
            guard let self else { return }
            statusItem.setHighlighted(isOpen)
            if !isOpen { preferences.lastMetric = panel.state.selected }
        }
        monitor.onUpdate = { [weak self] in
            guard let self else { return }
            statusItem.refresh()
            if preferences.sendsAlerts { alerts.check(monitor.reading, apps: monitor.apps) }
        }
        preferences.onChange = { [weak self] in self?.applyPreferences() }
        applyPreferences()
        monitor.start()

        if !preferences.hasLaunched {
            // La primera vez se presenta solo, en cuanto la barra ha colocado el icono.
            preferences.hasLaunched = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self else { return }
                panel.open(from: statusItem.button)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isOpen { panel.open(from: statusItem.button) }
        return false
    }

    private func applyPreferences() {
        monitor.interval = preferences.interval
        statusItem.config = preferences.bar
        statusItem.refresh()
        if preferences.usesHotKey, hotKey == nil {
            hotKey = HotKeyCenter.shared.register(keyCode: kVK_ANSI_8, modifiers: controlKey | shiftKey) { [weak self] in
                guard let self else { return }
                panel.toggle(nil, from: statusItem.button)
            }
        } else if !preferences.usesHotKey, let hotKey {
            HotKeyCenter.shared.unregister(hotKey)
            self.hotKey = nil
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Ajustes…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Abrir Monitor de Actividad", action: #selector(openActivityMonitor), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Salir de Octo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    @objc private func openSettings() { settings.show() }

    @objc private func openActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }
}
