import SwiftUI

/// Lo que se cuenta de cada brazo cuando está elegido.
struct DetailView: View {
    var monitor: Monitor
    var metric: Metric
    @Binding var range: ChartRange

    static let height: CGFloat = 306

    private var reading: Reading { monitor.reading }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            switch metric {
            case .cpu: cpu
            case .gpu: gpu
            case .memory: memory
            case .temperature: temperature
            case .power: power
            case .network: network
            case .disk: disk
            case .battery: battery
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .top)
    }

    // MARK: Cabecera

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(reading.text(metric, tight: false))
                .font(.system(size: 26, weight: .semibold).monospacedDigit())
            Text(caption).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            RangePicker(range: $range).fixedSize()
        }
        .frame(height: 30)
    }

    private var caption: String {
        switch metric {
        case .cpu: "\(Format.percent(reading.cpu.user)) apps, \(Format.percent(reading.cpu.system)) sistema"
        case .gpu: monitor.gpuCores.map { "\($0) núcleos gráficos" } ?? "gráficos"
        case .memory: "\(Format.memory(reading.memory.used)) de \(Format.memory(reading.memory.total))"
        case .temperature: reading.temperature.cpuHottest.map { "CPU, con un punto a \(Format.temperature($0))" } ?? "CPU"
        case .power: "gasta el Mac entero"
        case .network: monitor.network.name ?? "sin conexión"
        case .disk: "lectura y escritura"
        case .battery:
            if let battery = reading.battery { batteryState(battery) } else { "este Mac no tiene batería" }
        }
    }

    // MARK: Gráficas

    private func history(_ metric: Metric, ceiling: Double, floor: Double = 0, height: CGFloat = 64, format: @escaping (Double) -> String) -> some View {
        HistoryChart(top: .init(name: metric.title, points: points(monitor.history[metric]), color: Theme.series),
                     range: range, ceiling: ceiling, floor: floor, format: format)
            .frame(height: height)
    }

    private func points(_ series: Series) -> [Series.Point] {
        series.points(now: reading.time, window: range.rawValue, buckets: range == .minute ? 60 : 120)
    }

    private func flow(_ first: Series, _ firstName: String, _ second: Series, _ secondName: String) -> some View {
        let a = points(first), b = points(second)
        let ceiling = HistoryChart.niceCeiling((a + b).map(\.value).max() ?? 0, minimum: 100_000)
        return HistoryChart(top: .init(name: firstName, points: a, color: Theme.series),
                            bottom: .init(name: secondName, points: b, color: Theme.seriesAlt),
                            range: range, ceiling: ceiling, format: Format.rate)
            .frame(height: 92)
    }

    private func legend(_ color: Color, _ name: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(name).foregroundStyle(.secondary)
            Text(value).fontWeight(.medium).monospacedDigit()
        }
        .font(.system(size: 12))
    }

    // MARK: CPU

    private var cpu: some View {
        Group {
            history(.cpu, ceiling: 1, format: Format.percent)
            VStack(alignment: .leading, spacing: 7) {
                ForEach(CPUTopology.current.clusters) { cluster in
                    HStack(spacing: 0) {
                        Text(cluster.name).font(.system(size: 12, weight: .medium)).frame(width: 82, alignment: .leading)
                        Text(clusterSpeed(cluster.id)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 54, alignment: .leading)
                        Spacer(minLength: 0)
                        let isMany = cluster.cores.count > 12
                        SuckerRow(levels: cluster.cores.map { $0 < reading.cpu.cores.count ? reading.cpu.cores[$0] : 0 },
                                  first: cluster.cores.first ?? 0, size: isMany ? 11 : 15, spacing: isMany ? 3 : 4)
                            .fixedSize()
                    }
                    .frame(height: 16)
                }
            }
            AppList(title: "Quién la usa", unit: "núcleos", apps: monitor.apps.byCPU, amount: \.cores) { $0.cores < 0.05 ? "< 0,1" : Format.number($0.cores, decimals: 1) }
        }
    }

    private func clusterSpeed(_ index: Int) -> String {
        guard index < reading.frequency.clusters.count, reading.frequency.clusters[index] > 0 else { return "" }
        return Format.frequency(reading.frequency.clusters[index])
    }

    // MARK: GPU

    private var gpu: some View {
        Group {
            history(.gpu, ceiling: 1, format: Format.percent)
            HStack(spacing: 0) {
                Fact("Consumo", Format.watts(reading.power.gpu))
                Fact("Velocidad", reading.frequency.gpu.map(Format.frequency) ?? "en reposo")
                Fact("Memoria", Format.memory(reading.gpu?.memory ?? 0))
                Fact("Temperatura", Format.temperature(reading.temperature.gpu))
            }
            AppList(title: "Quién la usa", unit: "del tiempo", apps: monitor.apps.byGPU, limit: 5,
                    emptyText: "Ninguna app está dibujando ahora", amount: \.gpu) { $0.gpu < 0.01 ? "< 1 %" : Format.percent($0.gpu) }
        }
    }

    // MARK: Memoria

    private var memory: some View {
        let memory = reading.memory
        let parts: [(name: String, bytes: UInt64, opacity: Double)] = [
            ("Apps", memory.app, 1), ("Sistema", memory.wired, 0.68), ("Comprimida", memory.compressed, 0.44), ("Caché", memory.cached, 0.2),
        ]
        return Group {
            VStack(spacing: 8) {
                SplitBar(parts: parts.map { .init(name: $0.name, level: Double($0.bytes) / Double(max(1, memory.total)), opacity: $0.opacity) })
                    .frame(height: 16)
                HStack(spacing: 0) {
                    ForEach(parts, id: \.name) { part in
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 2).fill(Theme.series.opacity(part.opacity)).frame(width: 8, height: 8)
                                Text(part.name).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Text(Format.memory(part.bytes)).font(.system(size: 12.5, weight: .medium).monospacedDigit()).padding(.leading, 13)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            history(.memory, ceiling: 1, height: 44, format: Format.percent)
            HStack(spacing: 16) {
                StatusLabel(text: pressure(memory.pressure).0, severity: pressure(memory.pressure).1)
                Spacer()
                Text(memory.swap > 50_000_000 ? "\(Format.memory(memory.swap)) en el disco" : "Nada en el disco")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            AppList(title: "Quién la ocupa", unit: "memoria", apps: monitor.apps.byMemory, amount: { Double($0.memory) }) { Format.memory($0.memory) }
        }
    }

    private func pressure(_ pressure: MemoryReading.Pressure) -> (String, Severity) {
        switch pressure {
        case .normal: ("macOS va holgado", .calm)
        case .warning: ("macOS está apretando", .busy)
        case .critical: ("macOS no tiene más", .high)
        }
    }

    // MARK: Temperatura

    private var temperature: some View {
        let sensors: [(String, Double?)] = [("CPU", reading.temperature.cpu), ("GPU", reading.temperature.gpu), ("Disco", reading.temperature.ssd),
                                            ("Wi-Fi", reading.temperature.wifi), ("Batería", reading.temperature.battery)]
        return Group {
            history(.temperature, ceiling: 105, floor: 25, format: { Format.temperature($0) })
            VStack(spacing: 7) {
                ForEach(sensors.filter { $0.1 != nil }, id: \.0) { sensor in
                    row(sensor.0, Scale.temperature(sensor.1!), Format.temperature(sensor.1),
                        color: Theme.skin(heat: Scale.clamp((sensor.1! - 50) / 45)).color)
                }
            }
            if !reading.temperature.fans.isEmpty {
                VStack(spacing: 7) {
                    ForEach(reading.temperature.fans) { fan in
                        row(fan.name, fan.level, fan.rpm < 1 ? "parado" : Format.number(fan.rpm) + " rpm", color: Theme.series)
                    }
                }
            }
            if reading.thermalState != .nominal {
                StatusLabel(text: reading.thermalState == .fair ? "macOS empieza a notar el calor" : "macOS está frenando el chip para enfriarlo",
                            severity: reading.thermalState == .fair ? .busy : .high)
            }
        }
    }

    private func row(_ name: String, _ level: Double, _ value: String, color: Color) -> some View {
        HStack(spacing: 10) {
            Text(name).font(.system(size: 12, weight: .medium)).frame(width: 126, alignment: .leading)
            Meter(level: level, color: color)
            Text(value).font(.system(size: 12, weight: .medium).monospacedDigit()).frame(width: 66, alignment: .trailing)
        }
        .frame(height: 16)
        .accessibilityElement(children: .combine)
    }

    // MARK: Energía

    private var power: some View {
        let system = reading.power.system ?? 0, gpu = reading.power.gpu ?? 0
        let apps = min(monitor.apps.totalWatts, max(0, system - gpu))
        return Group {
            history(.power, ceiling: HistoryChart.niceCeiling(points(monitor.history[.power]).map(\.value).max() ?? 0, minimum: 20),
                    format: { Format.watts($0) })
            HStack(spacing: 0) {
                Fact("Tus apps", Format.watts(apps))
                Fact("Gráfica", Format.watts(gpu))
                Fact("Pantalla y resto", Format.watts(max(0, system - gpu - apps)))
            }
            AppList(title: "Quién la gasta", unit: "vatios", apps: monitor.apps.byEnergy, limit: 5, emptyText: "Ninguna app gasta apenas",
                    amount: \.watts) { Format.number($0.watts, decimals: $0.watts < 0.95 ? 2 : 1) }
        }
    }

    // MARK: Red y disco

    private var network: some View {
        Group {
            flow(monitor.history.networkIn, "Bajada", monitor.history.networkOut, "Subida")
            HStack {
                legend(Theme.series, "Bajada", Format.rate(reading.network.input))
                Spacer()
                legend(Theme.seriesAlt, "Subida", Format.rate(reading.network.output))
            }
            Divider()
            HStack(spacing: 0) {
                Fact("Bajado", Format.bytes(Double(reading.network.totalInput)))
                Fact("Subido", Format.bytes(Double(reading.network.totalOutput)))
                Fact("Interfaz", monitor.network.interface ?? "–")
            }
            if let address = monitor.network.address { CopyRow(label: "Tu dirección en esta red", value: address) }
            Text("Totales desde que se abrió Octo.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private var disk: some View {
        Group {
            flow(monitor.history.diskIn, "Lectura", monitor.history.diskOut, "Escritura")
            HStack {
                legend(Theme.series, "Lectura", Format.rate(reading.disk.input))
                Spacer()
                legend(Theme.seriesAlt, "Escritura", Format.rate(reading.disk.output))
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                ForEach(monitor.volumes.prefix(3)) { volume in
                    VStack(spacing: 5) {
                        HStack {
                            Text(volume.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                            Spacer()
                            Text("\(Format.bytes(Double(volume.free))) libres de \(Format.bytes(Double(volume.total)))")
                                .font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Meter(level: volume.usage, color: Theme.signal(volume.usage > 0.95 ? .high : volume.usage > 0.88 ? .busy : .calm), height: 6)
                    }
                }
            }
        }
    }

    // MARK: Batería

    @ViewBuilder
    private var battery: some View {
        if let battery = reading.battery {
            history(.battery, ceiling: 1, format: Format.percent)
            HStack(spacing: 0) {
                Fact("Salud", battery.health.map(Format.percent) ?? "–")
                Fact("Ciclos", battery.cycles.map(String.init) ?? "–")
                Fact(battery.watts ?? 0 >= 0 ? "Entran" : "Salen", Format.watts(battery.watts.map(abs)))
                Fact(battery.adapterWatts == nil ? "Temperatura" : "Cargador",
                     battery.adapterWatts.map { "\($0) W" } ?? Format.temperature(reading.temperature.battery))
            }
            AppList(title: "Quién la gasta", unit: "vatios", apps: monitor.apps.byEnergy, limit: 5, emptyText: "Ninguna app gasta apenas",
                    amount: \.watts) { Format.number($0.watts, decimals: $0.watts < 0.95 ? 2 : 1) }
        } else {
            Text("Este Mac va siempre enchufado, así que este brazo descansa.").font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }

    private func batteryState(_ battery: BatteryReading) -> String {
        if battery.isCharging { return battery.minutes.map { "llena en \(Format.duration(minutes: $0))" } ?? "cargando" }
        if battery.isPluggedIn { return battery.charge > 0.99 ? "llena y enchufada" : "enchufada, sin cargar" }
        return battery.minutes.map { "quedan \(Format.duration(minutes: $0))" } ?? "calculando lo que queda"
    }
}

// MARK: - Piezas

struct Fact: View {
    var label: String
    var value: String
    init(_ label: String, _ value: String) { self.label = label; self.value = value }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 13.5, weight: .medium).monospacedDigit()).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct StatusLabel: View {
    var text: String
    var severity: Severity

    var body: some View {
        Label {
            Text(text).font(.system(size: 12, weight: .medium))
        } icon: {
            Image(systemName: severity == .calm ? "checkmark.circle.fill" : severity == .busy ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 12)).foregroundStyle(Theme.signal(severity))
        }
        .labelStyle(TightLabel())
    }

    private struct TightLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View { HStack(spacing: 5) { configuration.icon; configuration.title } }
    }
}

private struct CopyRow: View {
    var label: String
    var value: String
    @State private var isHovering = false
    @State private var wasCopied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            wasCopied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { wasCopied = false }
        } label: {
            HStack {
                Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Text(wasCopied ? "Copiada" : value).font(.system(size: 12.5, weight: .medium).monospacedDigit())
                Image(systemName: wasCopied ? "checkmark" : "doc.on.doc").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            }
            .frame(height: 26).padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isHovering ? Theme.fill : .clear))
            .padding(.horizontal, -6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Copiar la dirección")
    }
}

struct RangePicker: View {
    @Binding var range: ChartRange
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ChartRange.allCases) { option in
                Button { withAnimation(.snappy(duration: 0.22)) { range = option } } label: {
                    Text(option.title).font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(option == range ? .primary : .secondary)
                        .padding(.horizontal, 8).frame(height: 20)
                        .background { if option == range { Capsule().fill(Theme.fillStrong).matchedGeometryEffect(id: "rango", in: space) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == range ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.fill))
    }
}
