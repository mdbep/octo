import AppKit
import Observation
import ServiceManagement

/// Los ajustes. Cada cambio se guarda y se aplica al momento.
@Observable
final class Preferences {
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var onChange: (() -> Void)?

    var bar: BarConfig { didSet { if bar != oldValue { bar.save(to: defaults); onChange?() } } }
    /// Segundos entre lecturas con el panel cerrado.
    var interval: Double { didSet { store(interval, "interval") } }
    var usesFahrenheit: Bool { didSet { store(usesFahrenheit, "fahrenheit") } }
    var usesHotKey: Bool { didSet { store(usesHotKey, "hotKey") } }
    var sendsAlerts: Bool { didSet { store(sendsAlerts, "alerts") } }
    @ObservationIgnored var lastMetric: Metric { didSet { defaults.set(lastMetric.rawValue, forKey: "metric") } }
    @ObservationIgnored var hasLaunched: Bool { didSet { defaults.set(hasLaunched, forKey: "launched") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["interval": 2.0, "hotKey": true, "fahrenheit": Locale.current.measurementSystem == .us])
        bar = BarConfig.load(from: defaults)
        interval = min(10, max(1, defaults.double(forKey: "interval")))
        usesFahrenheit = defaults.bool(forKey: "fahrenheit")
        usesHotKey = defaults.bool(forKey: "hotKey")
        sendsAlerts = defaults.bool(forKey: "alerts")
        lastMetric = defaults.string(forKey: "metric").flatMap(Metric.init) ?? .cpu
        hasLaunched = defaults.bool(forKey: "launched")
    }

    private func store(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        onChange?()
    }

    /// Abrir al iniciar sesión lo gestiona macOS, no Octo: se pregunta cada vez.
    static var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Octo: no se pudo cambiar el inicio de sesión: \(error)")
            }
        }
    }
}
