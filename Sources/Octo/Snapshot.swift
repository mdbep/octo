import AppKit
import SwiftUI

/// Modo interno (`Octo --snapshot <carpeta>`): dibuja cada pantalla con datos de ejemplo para revisar el diseño.
enum Snapshot {
    static func run(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for scheme in [ColorScheme.light, .dark] {
            let suffix = scheme == .dark ? "oscuro" : "claro"
            for (name, monitor) in [("calma", sample(busy: false)), ("carga", sample(busy: true))] {
                for metric in Metric.allCases where name == "calma" || [.cpu, .memory, .temperature, .battery].contains(metric) {
                    let state = PanelState(selected: metric)
                    state.isStill = true
                    write(PanelView(monitor: monitor, state: state).background(scheme == .dark ? Color(red: 0.11, green: 0.135, blue: 0.15) : Color(white: 0.965)),
                          scheme, to: directory.appendingPathComponent("panel-\(name)-\(metric.rawValue)-\(suffix).png"))
                }
                write(barStrip(monitor), scheme, to: directory.appendingPathComponent("barra-\(name)-\(suffix).png"))
            }
            write(skins().background(scheme == .dark ? Color(red: 0.11, green: 0.135, blue: 0.15) : Color(white: 0.965)), scheme,
                  to: directory.appendingPathComponent("piel-\(suffix).png"))
            let preferences = Preferences(defaults: UserDefaults(suiteName: "octo.snapshot")!)
            for tab in SettingsView.Tab.allCases {
                write(SettingsView(monitor: sample(busy: false), preferences: preferences, tab: tab).background(Color(nsColor: .windowBackgroundColor)),
                      scheme, to: directory.appendingPathComponent("ajustes-\(tab.rawValue.lowercased())-\(suffix).png"))
            }
        }
        UserDefaults(suiteName: "octo.snapshot")?.removePersistentDomain(forName: "octo.snapshot")
        print("Capturas en \(directory.path)")
    }

    /// La piel del pulpo a cada temperatura.
    private static func skins() -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(OctopusPose.size.width)), count: 4)) {
            ForEach([50, 60, 66, 71, 76, 81, 88, 98], id: \.self) { temperature in
                let reading: Reading = {
                    var reading = sample(busy: false).reading
                    reading.temperature.cpu = Double(temperature)
                    return reading
                }()
                VStack { OctopusStill(reading: reading, selected: nil); Text("\(temperature)°") }
            }
        }
        .padding(20)
    }

    private static func barStrip(_ monitor: Monitor) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(BarPalette.allCases) { palette in
                ForEach(BarConfig.presets, id: \.name) { preset in
                    Image(nsImage: BarRenderer.image(preset.items().map { BarContent.make($0, reading: monitor.reading, history: monitor.history) }, palette: palette))
                }
            }
        }
        .padding(12)
        .background(LinearGradient(colors: [Color(red: 0.45, green: 0.74, blue: 0.93), Color(red: 0.62, green: 0.84, blue: 0.96)], startPoint: .leading, endPoint: .trailing).opacity(0.9))
    }

    private static func write(_ view: some View, _ scheme: ColorScheme, to url: URL) {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let size = host.bounds.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Un Mac inventado, siempre igual, tranquilo o con mucha carga.
    static func sample(busy: Bool) -> Monitor {
        var reading = Reading()
        reading.time = 100_000
        reading.cpu.usage = busy ? 0.91 : 0.18
        reading.cpu.user = busy ? 0.78 : 0.13
        reading.cpu.system = busy ? 0.13 : 0.05
        let cores = CPUTopology.current.coreCount
        reading.cpu.cores = (0..<cores).map { busy ? 0.75 + 0.25 * abs(sin(Double($0) * 1.9)) : $0 >= cores - 6 ? 0.2 + 0.5 * abs(sin(Double($0) * 2.3)) : 0.16 * abs(sin(Double($0))) }
        reading.gpu = GPUReading(usage: busy ? 0.74 : 0.09, memory: 1_840_000_000)
        reading.memory = MemoryReading(total: 34_359_738_368, app: busy ? 24_600_000_000 : 13_200_000_000, wired: 3_400_000_000, compressed: busy ? 4_100_000_000 : 420_000_000,
                                       cached: busy ? 1_800_000_000 : 8_900_000_000, swap: busy ? 2_400_000_000 : 0, pressure: busy ? .warning : .normal)
        reading.temperature = TemperatureReading(cpu: busy ? 96 : 51, cpuHottest: busy ? 103 : 58, gpu: busy ? 82 : 46, ssd: 37, battery: 31, wifi: 44, fans: [
            Fan(id: 0, rpm: busy ? 5840 : 0, min: 2317, max: 7826, name: "Ventilador izquierdo"),
            Fan(id: 1, rpm: busy ? 6260 : 0, min: 2317, max: 7826, name: "Ventilador derecho"),
        ])
        reading.power = PowerReading(system: busy ? 88 : 14.2, gpu: busy ? 21 : 0.4)
        reading.network = ThroughputReading(input: 1_240_000, output: 186_000, totalInput: 2_840_000_000, totalOutput: 412_000_000)
        reading.disk = ThroughputReading(input: 34_000_000, output: 8_200_000)
        reading.battery = BatteryReading(charge: busy ? 0.17 : 0.82, minutes: busy ? 38 : 512, cycles: 41, health: 0.98, watts: busy ? -84 : -13.6)
        reading.frequency = FrequencyReading(clusters: busy ? [4400, 3900] : [3100, 1600], gpu: busy ? 1480 : 420)

        var history = History()
        for second in stride(from: -3600, through: 0, by: 2) {
            var past = reading
            let t = Double(second)
            let wave = 0.5 + 0.5 * sin(t / 9) * cos(t / 23), slow = 0.5 + 0.5 * sin(t / 310)
            past.time += t
            past.cpu.usage = second == 0 ? reading.cpu.usage : (busy ? 0.62 + 0.36 * wave : 0.08 + 0.2 * wave * slow)
            past.gpu!.usage = (busy ? 0.6 : 0.05) + 0.2 * wave * slow
            past.temperature.cpu = (busy ? 84 : 46) + 12 * slow * wave
            past.power.system = (busy ? 62 : 9) + 26 * slow * wave
            past.memory.app = UInt64(Double(reading.memory.app) * (0.9 + 0.1 * slow))
            past.network.input = 2_400_000 * wave * slow
            past.network.output = 700_000 * (1 - wave) * slow
            past.disk.input = 60_000_000 * wave * wave
            past.disk.output = 24_000_000 * (1 - wave) * slow
            past.battery!.charge = min(1, reading.battery!.charge - t / 3600 * 0.12)
            history.record(past, metrics: Set(Metric.allCases))
        }
        func app(_ id: pid_t, _ name: String, _ detail: String?, _ path: String, _ cores: Double, _ gigabytes: Double, _ watts: Double, _ gpu: Double) -> AppUsage {
            AppUsage(id: id, name: name, detail: detail, path: path, cores: cores, memory: UInt64(gigabytes * 1_073_741_824), watts: watts, gpu: gpu)
        }
        let scale = busy ? 6.0 : 1
        let apps = [
            app(9001, "Xcode", "swift-frontend ×12", "/Applications/Xcode.app", 1.9 * scale, 4.2, 5.8 * scale, 0.02),
            app(9002, "Safari", "18 procesos", "/Applications/Safari.app", 0.42, 3.1, 1.1, 0.06),
            app(9003, "Música", nil, "/System/Applications/Music.app", 0.11, 0.4, 0.31, 0.01),
            app(9004, "Mail", nil, "/System/Applications/Mail.app", 0.04, 0.6, 0.08, 0),
            app(9005, "Fotos", nil, "/System/Applications/Photos.app", 0.02, 1.7, 0.05, 0.004),
        ]
        var ranking = AppRanking()
        ranking.byCPU = apps
        ranking.byMemory = apps.sorted { $0.memory > $1.memory }
        ranking.byEnergy = apps
        ranking.byGPU = apps.filter { $0.gpu > 0 }.sorted { $0.gpu > $1.gpu }
        ranking.totalWatts = apps.reduce(0) { $0 + $1.watts }

        let monitor = Monitor()
        monitor.inject(reading: reading, history: history, apps: ranking,
                       volumes: [Volume(id: "/", name: "Macintosh HD", total: 1_995_000_000_000, free: 1_240_000_000_000),
                                 Volume(id: "/Volumes/Copia", name: "Copia", total: 1_000_000_000_000, free: 84_000_000_000)],
                       network: NetworkInfo(interface: "en0", name: "Wi-Fi", address: "192.168.0.10"), gpuCores: 40)
        return monitor
    }
}
