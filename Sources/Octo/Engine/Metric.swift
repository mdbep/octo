import Foundation

/// Las ocho cosas que Octo siente, una por brazo y en el mismo orden que en el panel.
enum Metric: String, CaseIterable, Codable, Identifiable {
    case cpu, gpu, memory, temperature, power, network, disk, battery

    var id: String { rawValue }
    var index: Int { Self.allCases.firstIndex(of: self)! }

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memoria"
        case .temperature: "Temperatura"
        case .power: "Energía"
        case .network: "Red"
        case .disk: "Disco"
        case .battery: "Batería"
        }
    }

    /// Etiqueta corta, para el pie de cada brazo y la barra de menús.
    var short: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "RAM"
        case .temperature: "TEMP"
        case .power: "GASTO"
        case .network: "RED"
        case .disk: "DISCO"
        case .battery: "BAT"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "cube.transparent"
        case .memory: "memorychip"
        case .temperature: "thermometer.medium"
        case .power: "bolt.fill"
        case .network: "arrow.up.arrow.down"
        case .disk: "internaldrive"
        case .battery: "battery.75percent"
        }
    }
}

// MARK: - Lecturas

struct CPUReading: Equatable {
    var usage = 0.0
    var user = 0.0
    var system = 0.0
    /// Carga de cada núcleo (0…1), en el orden lógico del sistema.
    var cores: [Double] = []
    var load1 = 0.0
}

struct GPUReading: Equatable {
    var usage = 0.0
    var memory: UInt64 = 0
}

struct MemoryReading: Equatable {
    enum Pressure: Int { case normal = 1, warning = 2, critical = 4 }
    var total: UInt64 = 1
    var app: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cached: UInt64 = 0
    var swap: UInt64 = 0
    var pressure = Pressure.normal

    var used: UInt64 { app + wired + compressed }
    var free: UInt64 { total > used + cached ? total - used - cached : 0 }
    var usage: Double { Double(used) / Double(total) }
}

struct Fan: Equatable, Identifiable {
    var id: Int
    var rpm: Double
    var min: Double
    var max: Double
    var name: String
    /// 0 parado o al mínimo, 1 a tope.
    var level: Double { max > min ? Swift.min(1, Swift.max(0, (rpm - min) / (max - min))) : 0 }
}

struct TemperatureReading: Equatable {
    var cpu: Double?
    var cpuHottest: Double?
    var gpu: Double?
    var ssd: Double?
    var battery: Double?
    var wifi: Double?
    var fans: [Fan] = []
}

struct PowerReading: Equatable {
    /// Consumo total del Mac, en vatios.
    var system: Double?
    var gpu: Double?
}

struct ThroughputReading: Equatable {
    /// Bytes por segundo. En la red, bajada y subida; en el disco, lectura y escritura.
    var input = 0.0
    var output = 0.0
    var totalInput: UInt64 = 0
    var totalOutput: UInt64 = 0
    var sum: Double { input + output }
}

struct BatteryReading: Equatable {
    var charge = 1.0
    var isCharging = false
    var isPluggedIn = false
    /// Minutos hasta vaciarse o llenarse, si macOS ya los ha calculado.
    var minutes: Int?
    var cycles: Int?
    var health: Double?
    /// Vatios que entran (positivo) o salen (negativo) de la batería.
    var watts: Double?
    var adapterWatts: Int?
}

struct Volume: Equatable, Identifiable {
    var id: String
    var name: String
    var total: Int64
    var free: Int64
    var usage: Double { total > 0 ? 1 - Double(free) / Double(total) : 0 }
}

struct NetworkInfo: Equatable {
    var interface: String?
    var name: String?
    var address: String?
}

/// Frecuencias medias mientras trabajan, en MHz.
struct FrequencyReading: Equatable {
    /// Una por grupo de núcleos, en el mismo orden que `CPUTopology.clusters`.
    var clusters: [Double] = []
    var gpu: Double?
}

struct Reading: Equatable {
    var time: TimeInterval = 0
    var cpu = CPUReading()
    var gpu: GPUReading?
    var memory = MemoryReading()
    var temperature = TemperatureReading()
    var power = PowerReading()
    var network = ThroughputReading()
    var disk = ThroughputReading()
    var battery: BatteryReading?
    var frequency = FrequencyReading()
    var thermalState = ProcessInfo.ThermalState.nominal

    /// Cuánto se llena el brazo de cada medida (0…1).
    func level(_ metric: Metric) -> Double {
        switch metric {
        case .cpu: cpu.usage
        case .gpu: gpu?.usage ?? 0
        case .memory: memory.usage
        case .temperature: Scale.temperature(temperature.cpu ?? temperature.gpu ?? 0)
        case .power: Scale.power(power.system ?? 0)
        case .network: Scale.throughput(network.sum)
        case .disk: Scale.throughput(disk.sum)
        case .battery: battery?.charge ?? 0
        }
    }

    /// `false` si este Mac no tiene el sensor (por ejemplo, la batería en un sobremesa).
    func isAvailable(_ metric: Metric) -> Bool {
        switch metric {
        case .gpu: gpu != nil
        case .temperature: temperature.cpu != nil || temperature.gpu != nil
        case .power: power.system != nil
        case .battery: battery != nil
        default: true
        }
    }
}

/// Convierte cada medida a un nivel de 0 a 1 para dibujarla.
enum Scale {
    static func clamp(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 0 }

    /// De 30 °C (frío) a 105 °C (el límite del chip).
    static func temperature(_ celsius: Double) -> Double { clamp((celsius - 30) / 75) }

    /// De 0 a 120 W, con raíz: los primeros vatios son los que más importan en un portátil.
    static func power(_ watts: Double) -> Double { clamp((max(0, watts) / 120).squareRoot()) }

    /// Logarítmica, de 1 KB/s a 1 GB/s: igual de legible con una web que con una copia de disco.
    static func throughput(_ bytes: Double) -> Double { bytes < 1000 ? 0 : clamp(log10(bytes / 1000) / 6) }
}

/// Lo seria que es una lectura. Decide el color de cada brazo y de la barra de menús.
enum Severity: Int, Comparable {
    case calm, busy, high
    static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
}

extension Reading {
    func severity(_ metric: Metric) -> Severity {
        switch metric {
        case .cpu: Self.grade(cpu.usage, 0.6, 0.85)
        case .gpu: Self.grade(gpu?.usage ?? 0, 0.7, 0.92)
        case .memory:
            // Una memoria llena no es un problema mientras macOS no vaya justo: manda la presión.
            switch memory.pressure {
            case .normal: memory.usage > 0.85 ? .busy : .calm
            case .warning: .busy
            case .critical: .high
            }
        case .temperature: Self.grade(temperature.cpu ?? temperature.gpu ?? 0, 75, 92)
        case .power: Self.grade(power.system ?? 0, 45, 80)
        case .network, .disk: .calm
        case .battery:
            if let battery, !battery.isPluggedIn {
                battery.charge <= 0.10 ? .high : battery.charge <= 0.20 ? .busy : .calm
            } else {
                .calm
            }
        }
    }

    private static func grade(_ value: Double, _ busy: Double, _ high: Double) -> Severity {
        value >= high ? .high : value >= busy ? .busy : .calm
    }
}
