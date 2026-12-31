import XCTest
@testable import Octo

final class FormatTests: XCTestCase {
    func testNumbersUseSpanishSeparators() {
        XCTAssertEqual(Format.number(12.34, decimals: 1), "12,3")
        XCTAssertEqual(Format.number(5840), "5.840")
        XCTAssertEqual(Format.number(1_234_567), "1.234.567")
        XCTAssertEqual(Format.number(0.04, decimals: 1), "0,0")
        XCTAssertEqual(Format.number(-0.04, decimals: 1), "0,0")
        XCTAssertEqual(Format.number(-3.25, decimals: 1), "-3,3")
        XCTAssertEqual(Format.number(9.96, decimals: 1), "10,0")
        XCTAssertEqual(Format.number(.nan), "–")
    }

    func testRatesChangeUnitBeforeOverflowing() {
        XCTAssertEqual(Format.tightRate(0), "0K")
        XCTAssertEqual(Format.tightRate(340_000), "340K")
        XCTAssertEqual(Format.tightRate(999_700), "1,0M")
        XCTAssertEqual(Format.tightRate(1_240_000), "1,2M")
        XCTAssertEqual(Format.rate(42_000_000), "42 MB/s")
        XCTAssertEqual(Format.bytes(1_240_000_000_000), "1,2 TB")
    }

    func testWattsAndDurations() {
        XCTAssertEqual(Format.watts(9.96), "10 W")
        XCTAssertEqual(Format.watts(4.24), "4,2 W")
        XCTAssertEqual(Format.watts(nil), "–")
        XCTAssertEqual(Format.duration(minutes: 48), "48 min")
        XCTAssertEqual(Format.duration(minutes: 512), "8 h 32 min")
        XCTAssertEqual(Format.duration(minutes: 4560), "3 d 4 h")
    }

    func testMemoryCountsLikeMacOS() {
        XCTAssertEqual(Format.memory(137_438_953_472), "128 GB")
        XCTAssertEqual(Format.memory(420_000_000), "401 MB")
    }
}

final class ScaleTests: XCTestCase {
    func testLevelsStayBetweenZeroAndOne() {
        for value in [-50.0, 0, 30, 67, 105, 400, .nan, .infinity] {
            for level in [Scale.temperature(value), Scale.power(value), Scale.throughput(value * 1e7)] {
                XCTAssertTrue((0...1).contains(level), "\(value) da \(level)")
            }
        }
        XCTAssertEqual(Scale.throughput(1_000_000), 0.5, accuracy: 0.001)
    }

    func testMissingSensorsAreNotAvailable() {
        var reading = Reading()
        XCTAssertFalse(reading.isAvailable(.battery))
        XCTAssertFalse(reading.isAvailable(.temperature))
        XCTAssertEqual(reading.text(.battery), "–")
        reading.battery = BatteryReading(charge: 0.5)
        XCTAssertEqual(reading.text(.battery), "50%")
    }

    func testFullMemoryIsOnlyAlarmingUnderPressure() {
        var reading = Reading()
        reading.memory = MemoryReading(total: 100, app: 95)
        XCTAssertEqual(reading.severity(.memory), .busy)
        reading.memory.pressure = .critical
        XCTAssertEqual(reading.severity(.memory), .high)
    }

    func testBatteryIsCalmWhilePluggedIn() {
        var reading = Reading()
        reading.battery = BatteryReading(charge: 0.05, isPluggedIn: true)
        XCTAssertEqual(reading.severity(.battery), .calm)
        reading.battery?.isPluggedIn = false
        XCTAssertEqual(reading.severity(.battery), .high)
    }
}

final class SeriesTests: XCTestCase {
    func testKeepsOnlyTheNewestSamples() {
        var series = Series()
        for index in 0..<(Series.capacity + 10) { series.append(Double(index), at: Double(index)) }
        XCTAssertEqual(series.count, Series.capacity)
        XCTAssertEqual(series.last, Double(Series.capacity + 9))
        XCTAssertEqual(series.tail(3), [Double(Series.capacity + 7), Double(Series.capacity + 8), Double(Series.capacity + 9)])
    }

    func testPointsCoverTheWindowInOrder() {
        var series = Series()
        for second in 0...200 { series.append(Double(second), at: Double(second)) }
        let points = series.points(now: 200, window: 60, buckets: 60)
        XCTAssertEqual(points.last?.x, 1)
        XCTAssertEqual(points.last?.value, 200)
        XCTAssertLessThanOrEqual(points.first!.x, 0.02)
        XCTAssertEqual(points.map(\.x), points.map(\.x).sorted())
    }

    func testLongWindowsAreAveraged() {
        var series = Series()
        for second in 0..<3600 { series.append(second % 2 == 0 ? 0 : 1, at: Double(second)) }
        let points = series.points(now: 3599, window: 3600, buckets: 120)
        XCTAssertLessThanOrEqual(points.count, 122)
        XCTAssertEqual(points[50].value, 0.5, accuracy: 0.02)
    }

    func testEmptySeriesHasNoPoints() { XCTAssertTrue(Series().points(now: 10, window: 60).isEmpty) }
}

final class SamplerTests: XCTestCase {
    func testRatesSurviveCountersGoingBackwards() {
        var meter = RateMeter()
        XCTAssertEqual(meter.update(time: 0, input: 1000, output: 500).sum, 0)
        let normal = meter.update(time: 2, input: 5000, output: 500)
        XCTAssertEqual(normal.input, 2000)
        XCTAssertEqual(normal.totalInput, 4000)
        XCTAssertEqual(meter.update(time: 4, input: 10, output: 10).sum, 0)
    }

    func testProcessSummaries() {
        XCTAssertNil(ProcessSampler.summary([("Mail", 1)], app: "Mail"))
        XCTAssertEqual(ProcessSampler.summary([("claude", 0.1), ("node", 1), ("node", 2)], app: "claude"), "node ×2")
        XCTAssertEqual(ProcessSampler.summary([("Google Chrome", 3), ("Google Chrome Helper", 1)], app: "Google Chrome"), "2 procesos")
    }

    func testNestedAppsBelongToTheOuterOne() {
        XCTAssertEqual(ProcessSampler.outermostApp("/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator"), "/Applications/Xcode.app")
        XCTAssertNil(ProcessSampler.outermostApp("/usr/bin/top"))
    }

    func testShortNames() {
        XCTAssertEqual(ProcessSampler.shortName("com.apple.Virtualization.VirtualMachine"), "VirtualMachine")
        XCTAssertEqual(ProcessSampler.shortName("node"), "node")
    }

    func testClusterNames() {
        XCTAssertEqual(IOReportSampler.cluster("PCPU3"), "P")
        XCTAssertEqual(IOReportSampler.cluster("MCPU11"), "M")
        XCTAssertEqual(IOReportSampler.cluster("ECPU0"), "E")
        XCTAssertNil(IOReportSampler.cluster("GPUPH"))
    }

    func testFrequencyTablesInHertzAndKilohertz() {
        func table(_ frequencies: [UInt32]) -> Data {
            frequencies.reduce(into: Data()) { data, value in
                withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
                withUnsafeBytes(of: UInt32(700).littleEndian) { data.append(contentsOf: $0) }
            }
        }
        XCTAssertEqual(IOReportSampler.parseTable(table([1_308_000, 4_608_000])), [1308, 4608])
        XCTAssertEqual(IOReportSampler.parseTable(table([0, 338_000_000, 1_620_000_000])), [338, 1620])
    }

    func testGPUClientNames() {
        XCTAssertEqual(GPUSampler.pid("pid 481, WindowServer"), 481)
        XCTAssertNil(GPUSampler.pid("WindowServer"))
    }

    func testThisMacAnswers() {
        let engine = Engine()
        _ = engine.step(.init(bar: [], detailed: true))
        Thread.sleep(forTimeInterval: 0.6)
        let reading = engine.step(.init(bar: [], detailed: true)).reading
        XCTAssertGreaterThan(reading.memory.used, 0)
        XCTAssertLessThan(reading.memory.used, reading.memory.total)
        XCTAssertEqual(reading.cpu.cores.count, CPUTopology.current.coreCount)
        XCTAssertTrue(reading.cpu.cores.allSatisfy { (0...1).contains($0) })
    }
}

final class HeadlineTests: XCTestCase {
    private var reading: Reading {
        var reading = Reading()
        reading.cpu.cores = [Double](repeating: 0.1, count: 10)
        reading.cpu.usage = 0.1
        return reading
    }

    func testCalm() {
        let headline = Headline.make(reading: reading, apps: AppRanking(), uptime: 7200)
        XCTAssertEqual(headline.text, "Todo en calma")
        XCTAssertEqual(headline.detail, "Encendido hace 2 h")
        XCTAssertNil(headline.metric)
    }

    func testNamesTheAppThatIsWorking() {
        var apps = AppRanking()
        apps.byCPU = [AppUsage(id: 0, name: "macOS", cores: 6, isSystem: true), AppUsage(id: 7, name: "Xcode", detail: "node ×2", folder: "pulpo", cores: 5.2)]
        let headline = Headline.make(reading: reading, apps: apps, uptime: 0)
        XCTAssertEqual(headline.text, "Xcode está a tope")
        XCTAssertEqual(headline.detail, "Usa 5,2 de 10 núcleos con node ×2")
        XCTAssertEqual(headline.metric, .cpu)
    }

    func testHalfTheMacIsNotEverything() {
        var apps = AppRanking()
        apps.byCPU = [AppUsage(id: 7, name: "Xcode", cores: 3)]
        XCTAssertEqual(Headline.make(reading: reading, apps: apps, uptime: 0).text, "Xcode está trabajando duro")
        var busy = reading
        busy.cpu.usage = 0.9
        XCTAssertEqual(Headline.make(reading: busy, apps: apps, uptime: 0).text, "Mucho trabajo a la vez")
    }

    func testAnEmptyBatteryComesFirst() {
        var reading = reading
        reading.temperature.cpu = 99
        reading.battery = BatteryReading(charge: 0.08, minutes: 12)
        let headline = Headline.make(reading: reading, apps: AppRanking(), uptime: 0)
        XCTAssertEqual(headline.metric, .battery)
        XCTAssertEqual(headline.detail, "Quedan 12 min")
        XCTAssertEqual(headline.severity, .high)
    }
}

final class AlertTests: XCTestCase {
    func testWaitsBeforeInterruptingAndDoesNotRepeat() {
        var rules = AlertRules(), reading = Reading()
        reading.temperature.cpu = 98
        func at(_ time: TimeInterval) -> AlertRules.Alert? { reading.time = time; return rules.evaluate(reading, apps: AppRanking()) }
        XCTAssertNil(at(100))
        XCTAssertNil(at(120))
        XCTAssertEqual(at(131)?.kind, .heat)
        XCTAssertNil(at(140))
        XCTAssertNil(at(1000))
        XCTAssertEqual(at(131 + AlertRules.silence)?.kind, .heat)
    }

    func testForgetsShortSpikes() {
        var rules = AlertRules(), reading = Reading()
        for (time, temperature) in [(0.0, 98.0), (20, 60), (40, 98), (60, 98)] {
            reading.time = time
            reading.temperature.cpu = temperature
            XCTAssertNil(rules.evaluate(reading, apps: AppRanking()))
        }
    }
}

final class BarTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "octo.tests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    func testConfigSurvivesARoundTrip() {
        let store = defaults()
        XCTAssertEqual(BarConfig.load(from: store).items.count, BarConfig.standard.items.count)
        let config = BarConfig(items: [BarItem(metric: .cpu, style: .cores), .octopus()], palette: .color)
        config.save(to: store)
        XCTAssertEqual(BarConfig.load(from: store), config)
    }

    func testImpossibleStylesAreDropped() {
        let store = defaults()
        BarConfig(items: [BarItem(metric: .network, style: .ring), BarItem(metric: .cpu, style: .ring)]).save(to: store)
        XCTAssertEqual(BarConfig.load(from: store).items.map(\.metric), [.cpu])
        BarConfig(items: []).save(to: store)
        XCTAssertFalse(BarConfig.load(from: store).items.isEmpty)
    }

    func testOnlyReadsWhatTheBarShows() {
        XCTAssertEqual(BarConfig(items: [BarItem(metric: .cpu, style: .value)]).metrics, [.cpu])
        XCTAssertEqual(BarConfig(items: [.octopus()]).metrics, Set(Metric.allCases))
    }

    func testWidthDoesNotJumpBetweenOneAndTwoDigits() {
        func width(_ usage: Double) -> CGFloat {
            var reading = Reading()
            reading.cpu.usage = usage
            return BarRenderer.layout([BarContent.make(BarItem(metric: .cpu, style: .value), reading: reading, history: History())]).width
        }
        XCTAssertEqual(width(0.04), width(0.57))
    }

    func testTinyChangesDoNotRedraw() {
        var a = Reading(), b = Reading()
        a.cpu.usage = 0.301
        b.cpu.usage = 0.303
        let item = BarItem(metric: .cpu, style: .value)
        XCTAssertEqual(BarContent.make(item, reading: a, history: History()), BarContent.make(item, reading: b, history: History()))
    }

    func testClicksFindTheirItem() {
        let contents = [BarItem.octopus(), BarItem(metric: .cpu, style: .value)].map { BarContent.make($0, reading: Reading(), history: History()) }
        let layout = BarRenderer.layout(contents)
        XCTAssertEqual(layout.index(at: 2), 0)
        XCTAssertEqual(layout.index(at: layout.width - 2), 1)
        XCTAssertEqual(layout.index(at: -40), 0)
    }
}

final class PanelTests: XCTestCase {
    private func makePanel() -> PanelController {
        _ = NSApplication.shared
        return PanelController(monitor: Monitor(), state: PanelState(selected: .cpu))
    }

    func testAnyItemClosesAnOpenPanel() {
        let panel = makePanel()
        panel.toggle(.cpu, from: nil)
        XCTAssertTrue(panel.isOpen)
        panel.toggle(.memory, from: nil)
        XCTAssertFalse(panel.isOpen)
    }

    /// En la barra de menús, el mismo clic llega primero como clic fuera y después como clic en el icono.
    func testTheClickThatClosesDoesNotReopen() {
        let panel = makePanel()
        panel.toggle(.cpu, from: nil)
        panel.dismiss()
        panel.toggle(.cpu, from: nil)
        XCTAssertFalse(panel.isOpen)
        // El siguiente clic ya es otro.
        panel.toggle(.cpu, from: nil)
        XCTAssertTrue(panel.isOpen)
        panel.close()
    }

    func testOpensAgainAfterClickingElsewhere() {
        let panel = makePanel()
        panel.toggle(.cpu, from: nil)
        panel.dismiss()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
        panel.toggle(.cpu, from: nil)
        XCTAssertTrue(panel.isOpen)
        panel.close()
    }
}

final class OctopusTests: XCTestCase {
    func testSuckersFollowTheLevel() {
        var pose = OctopusPose()
        pose.arms[2].level.value = 0.5
        XCTAssertEqual(pose.shape(2).suckers.map { $0.w }.reduce(0, +), 4, accuracy: 0.01)
        pose.arms[2].isAvailable = false
        XCTAssertEqual(pose.shape(2).suckers.map { $0.w }.reduce(0, +), 0)
    }

    func testStaysPutAfterALongPause() {
        var pose = OctopusPose()
        var reading = Reading()
        reading.cpu.usage = 1
        pose.update(reading: reading, selected: .cpu, hovered: nil)
        for _ in 0..<400 { pose.advance(5) }
        XCTAssertEqual(pose.arms[0].level.value, 1, accuracy: 0.01)
        let points = (0..<8).flatMap { pose.shape($0).points }
        XCTAssertTrue(points.allSatisfy { $0.x.isFinite && $0.y.isFinite && (-20...404).contains($0.x) && (0...230).contains($0.y) })
    }

    func testShaderCompiles() throws {
        try XCTSkipIf(OctopusRenderer.shared == nil && ProcessInfo.processInfo.environment["CI"] != nil, "Sin GPU")
        XCTAssertNotNil(OctopusRenderer.shared?.image(OctopusPose(), dark: true, scale: 1))
    }

    func testCurveNeverOvershoots() {
        let points = [0, 0, 10, 10, 0].enumerated().map { CGPoint(x: Double($0.offset), y: $0.element) }
        XCTAssertEqual(HistoryChart.monotoneSlopes(points), [0, 0, 0, 0, -10])
        XCTAssertEqual(HistoryChart.niceCeiling(41, minimum: 20), 50)
        XCTAssertEqual(HistoryChart.niceCeiling(0, minimum: 20), 20)
    }
}
