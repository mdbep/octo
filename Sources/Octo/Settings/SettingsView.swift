import AppKit
import SwiftUI

struct SettingsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case bar = "Barra", general = "General"
        var id: String { rawValue }
        var symbol: String { self == .bar ? "menubar.rectangle" : "gearshape" }
    }

    var monitor: Monitor
    @Bindable var preferences: Preferences
    @State var tab = Tab.bar

    static let width: CGFloat = 560

    var body: some View {
        VStack(spacing: 0) {
            Picker("Sección", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .padding(.top, 4).padding(.bottom, 18)
            Group {
                switch tab {
                case .bar: BarEditor(monitor: monitor, preferences: preferences)
                case .general: GeneralSettings(preferences: preferences)
                }
            }
            .padding(.horizontal, 26).padding(.bottom, 26)
        }
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralSettings: View {
    @Bindable var preferences: Preferences
    @State private var opensAtLogin = Preferences.opensAtLogin
    @State private var alertsDenied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            row("Abrir al iniciar sesión") {
                Toggle("", isOn: $opensAtLogin).onChange(of: opensAtLogin) { _, value in
                    guard value != Preferences.opensAtLogin else { return }
                    Preferences.opensAtLogin = value
                    opensAtLogin = Preferences.opensAtLogin
                }
            }
            row("Abrir el panel con ⌃⇧8", "Funciona en cualquier app, aunque el icono quede tapado por la cámara.") {
                Toggle("", isOn: $preferences.usesHotKey)
            }
            row("Avisarme si algo va mal", alertsDenied ? "macOS tiene bloqueados los avisos de Octo. Actívalos en Ajustes del Sistema, en Notificaciones."
                : "Mucho calor, falta de memoria o una app atascada a tope durante cinco minutos.") {
                Toggle("", isOn: $preferences.sendsAlerts).onChange(of: preferences.sendsAlerts) { _, value in
                    guard value else { alertsDenied = false; return }
                    AlertCenter.requestPermission { granted in
                        alertsDenied = !granted
                        if !granted { preferences.sendsAlerts = false }
                    }
                }
            }
            Divider()
            row("Actualizar la barra cada", "Con el panel abierto siempre es cada segundo.") {
                Picker("", selection: $preferences.interval) {
                    Text("1 segundo").tag(1.0)
                    Text("2 segundos").tag(2.0)
                    Text("5 segundos").tag(5.0)
                }
                .fixedSize()
            }
            row("Temperatura en") {
                Picker("", selection: $preferences.usesFahrenheit) {
                    Text("Celsius").tag(false)
                    Text("Fahrenheit").tag(true)
                }
                .fixedSize()
            }
            Divider()
            HStack {
                Text("Octo \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "en desarrollo")")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Salir de Octo") { NSApp.terminate(nil) }
            }
            .font(.system(size: 12))
        }
        .toggleStyle(.switch).labelsHidden()
        .onAppear { opensAtLogin = Preferences.opensAtLogin }
    }

    private func row(_ title: String, _ caption: String? = nil, @ViewBuilder control: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let caption { Text(caption).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            control().accessibilityLabel(title)
        }
    }
}

final class SettingsController: NSObject, NSWindowDelegate {
    private let monitor: Monitor
    private let preferences: Preferences
    private var window: NSWindow?

    init(monitor: Monitor, preferences: Preferences) {
        self.monitor = monitor
        self.preferences = preferences
    }

    func show() {
        if window == nil {
            let controller = NSHostingController(rootView: SettingsView(monitor: monitor, preferences: preferences))
            controller.sizingOptions = [.preferredContentSize]
            let window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable]
            window.title = "Ajustes de Octo"
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // La ventana se rehace la próxima vez; cerrada no debe ocupar memoria ni actualizarse.
        window?.contentViewController = nil
        window = nil
    }
}
