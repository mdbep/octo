import Foundation

/// Cómo se dibuja una medida en la barra de menús.
enum BarStyle: String, Codable, CaseIterable, Identifiable {
    case octopus, value, number, graph, bar, ring, cores, flow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .octopus: "Pulpo"
        case .value: "Etiqueta"
        case .number: "Icono"
        case .graph: "Gráfica"
        case .bar: "Barra"
        case .ring: "Anillo"
        case .cores: "Núcleos"
        case .flow: "Dos sentidos"
        }
    }

    static func available(for metric: Metric) -> [BarStyle] {
        switch metric {
        case .cpu: [.value, .number, .graph, .cores, .bar, .ring]
        case .gpu, .memory, .battery: [.value, .number, .graph, .bar, .ring]
        case .temperature, .power: [.value, .number, .graph, .bar]
        case .network, .disk: [.flow, .value, .number, .graph]
        }
    }
}

struct BarItem: Codable, Equatable, Identifiable {
    var id = UUID()
    /// `nil` es el pulpo, que las enseña todas a la vez.
    var metric: Metric?
    var style: BarStyle

    static func octopus() -> BarItem { BarItem(metric: nil, style: .octopus) }

    var title: String { metric?.title ?? "Pulpo" }
}

enum BarPalette: String, Codable, CaseIterable, Identifiable {
    case mono, alerts, color
    var id: String { rawValue }
    var title: String {
        switch self {
        case .mono: "Siempre monocromo"
        case .alerts: "Color solo si hay algo que mirar"
        case .color: "Siempre en color"
        }
    }
}

struct BarConfig: Codable, Equatable {
    var items: [BarItem]
    var palette: BarPalette = .alerts

    static let standard = BarConfig(items: [.octopus(), BarItem(metric: .cpu, style: .value), BarItem(metric: .memory, style: .value),
                                            BarItem(metric: .temperature, style: .value)])

    static let presets: [(name: String, items: () -> [BarItem])] = [
        ("Solo el pulpo", { [.octopus()] }),
        ("Esencial", { standard.items.map { BarItem(metric: $0.metric, style: $0.style) } }),
        ("Portátil", { [.octopus(), BarItem(metric: .power, style: .value), BarItem(metric: .battery, style: .ring)] }),
        ("Todo a la vista", {
            [.octopus(), BarItem(metric: .cpu, style: .cores), BarItem(metric: .cpu, style: .value), BarItem(metric: .memory, style: .value),
             BarItem(metric: .temperature, style: .value), BarItem(metric: .network, style: .flow)]
        }),
    ]

    /// Lo que hay que leer a cada paso para dibujar esta barra.
    var metrics: Set<Metric> {
        Set(items.flatMap { $0.style == .octopus ? Metric.allCases : [$0.metric].compactMap { $0 } })
    }

    private static let key = "bar"

    static func load(from defaults: UserDefaults = .standard) -> BarConfig {
        guard let data = defaults.data(forKey: key), var config = try? JSONDecoder().decode(BarConfig.self, from: data) else { return .standard }
        // Una barra vacía dejaría la app sin nada que pulsar.
        config.items.removeAll { item in item.metric.map { !BarStyle.available(for: $0).contains(item.style) } ?? (item.style != .octopus) }
        return config.items.isEmpty ? .standard : config
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
