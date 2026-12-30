import Foundation

/// Modo interno (`Octo --check`): lee este Mac de verdad, lo enseña y mide lo que cuesta cada lectura.
enum Check {
    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let engine = Engine()
        _ = engine.step(.init(bar: [], detailed: true))
        Thread.sleep(forTimeInterval: 2.1)
        let result = engine.step(.init(bar: [], detailed: true))
        let reading = result.reading
        for metric in Metric.allCases {
            print("\(metric.title.padding(toLength: 12, withPad: " ", startingAt: 0)) \(reading.text(metric, tight: false).padding(toLength: 12, withPad: " ", startingAt: 0)) nivel \(Format.percent(reading.level(metric)))")
        }
        print("Núcleos      " + CPUTopology.current.clusters.enumerated().map { index, cluster in
            "\(cluster.cores.count) \(cluster.name)" + (index < reading.frequency.clusters.count ? " a \(Format.frequency(reading.frequency.clusters[index]))" : "")
        }.joined(separator: ", "))
        print("Sensores     GPU \(Format.temperature(reading.temperature.gpu)), disco \(Format.temperature(reading.temperature.ssd)), batería \(Format.temperature(reading.temperature.battery)); "
            + reading.temperature.fans.map { "\($0.name) \(Format.number($0.rpm)) rpm" }.joined(separator: ", "))
        print("Memoria      apps \(reading.memory.app >> 20) MB, sistema \(reading.memory.wired >> 20) MB, comprimida \(reading.memory.compressed >> 20) MB, caché \(reading.memory.cached >> 20) MB")
        for app in result.apps?.byCPU ?? [] {
            print("App          \(app.name)\(app.detail.map { " (\($0))" } ?? ""): \(Format.number(app.cores, decimals: 2)) núcleos, \(Format.memory(app.memory)), \(Format.watts(app.watts))")
        }
        let headline = Headline.make(reading: reading, apps: result.apps ?? AppRanking(), uptime: ProcessInfo.processInfo.systemUptime)
        print("Dice         «\(headline.text). \(headline.detail)»")

        for (name, request) in [("barra", Engine.Request(bar: BarConfig.standard.metrics, detailed: false)), ("panel", .init(bar: [], detailed: true))] {
            var worst = 0.0, total = 0.0
            let before = cpuTime()
            for _ in 0..<10 {
                Thread.sleep(forTimeInterval: name == "panel" ? 1 : 2)
                let start = DispatchTime.now().uptimeNanoseconds
                _ = engine.step(request)
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
                worst = max(worst, elapsed)
                total += elapsed
            }
            print("Coste \(name)  media \(Format.number(total / 10, decimals: 2)) ms, máximo \(Format.number(worst, decimals: 2)) ms, CPU \(Format.number((cpuTime() - before) / (name == "panel" ? 10 : 20) * 100, decimals: 3)) % de un núcleo")
        }
    }

    private static func cpuTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }
}
