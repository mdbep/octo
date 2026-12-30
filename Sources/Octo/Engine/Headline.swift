import Foundation

/// La frase de arriba del panel: qué le pasa al Mac ahora mismo, dicho en cristiano.
struct Headline: Equatable {
    var text: String
    var detail: String
    var severity: Severity
    /// El brazo del que habla la frase, para poder ir a él con un clic.
    var metric: Metric?

    static func make(reading: Reading, apps: AppRanking, uptime: TimeInterval) -> Headline {
        let topCPU = apps.byCPU.first { !$0.isSystem }
        let topMemory = apps.byMemory.first
        let cores = max(1, reading.cpu.cores.count)

        // De más a menos urgente: solo se cuenta lo primero que importe.
        if let battery = reading.battery, !battery.isPluggedIn, battery.charge <= 0.20 {
            let time = battery.minutes.map { "Quedan \(Format.duration(minutes: $0))" } ?? "Queda un \(Format.percent(battery.charge))"
            return Headline(text: "Busca el cargador",
                            detail: culprit(time, apps.byEnergy.first, { $0.watts > 3 }, { "\($0.name) gasta \(Format.watts($0.watts))" }),
                            severity: battery.charge <= 0.10 ? .high : .busy, metric: .battery)
        }
        if reading.memory.pressure == .critical {
            return Headline(text: "Sin memoria libre",
                            detail: culprit("macOS está usando el disco como memoria", topMemory, { _ in true }, { "\($0.name) ocupa \(Format.memory($0.memory))" }),
                            severity: .high, metric: .memory)
        }
        if reading.thermalState == .serious || reading.thermalState == .critical {
            return Headline(text: "El Mac va frenado por el calor",
                            detail: culprit("CPU a \(Format.temperature(reading.temperature.cpu))", topCPU, { $0.cores > 0.5 }, { "sobre todo por \($0.name)" }),
                            severity: .high, metric: .temperature)
        }
        if reading.severity(.temperature) == .high {
            return Headline(text: "Está muy caliente",
                            detail: culprit("CPU a \(Format.temperature(reading.temperature.cpu))", topCPU, { $0.cores > 0.5 }, { "sobre todo por \($0.name)" }),
                            severity: .high, metric: .temperature)
        }
        if reading.memory.pressure == .warning {
            return Headline(text: "La memoria va justa",
                            detail: culprit("\(Format.percent(reading.memory.usage)) en uso", topMemory, { _ in true }, { "\($0.name) ocupa \(Format.memory($0.memory))" }),
                            severity: .busy, metric: .memory)
        }
        if let app = topCPU, app.cores > max(1.5, Double(cores) * 0.2), app.cores > reading.cpu.usage * Double(cores) * 0.5 {
            let severity = max(.busy, reading.severity(.cpu))
            // «A tope» solo si de verdad se queda con medio Mac.
            return Headline(text: "\(app.name) está \(app.cores > Double(cores) * 0.5 ? "a tope" : "trabajando duro")",
                            detail: "Usa \(Format.number(app.cores, decimals: 1)) de \(cores) núcleos" + (app.detail.map { " con \($0)" } ?? ""),
                            severity: severity, metric: .cpu)
        }
        if reading.severity(.cpu) != .calm {
            return Headline(text: "Mucho trabajo a la vez", detail: "CPU al \(Format.percent(reading.cpu.usage)), repartida entre varias apps",
                            severity: reading.severity(.cpu), metric: .cpu)
        }
        if reading.severity(.gpu) != .calm {
            return Headline(text: "La gráfica está a tope",
                            detail: culprit("GPU al \(Format.percent(reading.gpu?.usage ?? 0))", apps.byGPU.first, { $0.gpu > 0.2 }, { "sobre todo por \($0.name)" }),
                            severity: .busy, metric: .gpu)
        }
        if reading.network.sum > 5_000_000 {
            let down = reading.network.input >= reading.network.output
            return Headline(text: down ? "Descargando" : "Subiendo",
                            detail: "\(Format.rate(down ? reading.network.input : reading.network.output)) por la red",
                            severity: .calm, metric: .network)
        }
        let awake = "Encendido hace \(Format.duration(minutes: Int(uptime / 60)))"
        return Headline(text: reading.cpu.usage < 0.03 ? "Dormitando" : "Todo en calma", detail: awake, severity: .calm, metric: nil)
    }

    private static func culprit(_ start: String, _ app: AppUsage?, _ matters: (AppUsage) -> Bool, _ describe: (AppUsage) -> String) -> String {
        guard let app, matters(app) else { return start }
        return start + ", " + describe(app)
    }
}
