import AppKit
import Observation

/// El motor: lee los sensores en segundo plano y publica el resultado en el hilo principal.
///
/// Ahorra todo lo que puede. Con el panel cerrado solo lee a cada paso lo que se ve en la barra de menús;
/// el resto lo toma de vez en cuando para que haya historial. Con la pantalla apagada se para del todo.
@Observable
final class Monitor {
    private(set) var reading = Reading()
    private(set) var apps = AppRanking()
    private(set) var volumes: [Volume] = []
    private(set) var network = NetworkInfo()
    private(set) var headline = Headline(text: "Despertando…", detail: " ", severity: .calm, metric: nil)
    @ObservationIgnored private(set) var history = History()
    @ObservationIgnored private(set) var gpuCores: Int?
    /// Se llama en el hilo principal después de cada lectura.
    @ObservationIgnored var onUpdate: (() -> Void)?

    /// Lo que hay que leer en cada paso con el panel cerrado.
    @ObservationIgnored var barMetrics: Set<Metric> = [] { didSet { if barMetrics != oldValue { reschedule() } } }
    @ObservationIgnored var interval: TimeInterval = 2 { didSet { if interval != oldValue { reschedule() } } }
    @ObservationIgnored var isDetailed = false { didSet { if isDetailed != oldValue { reschedule(now: isDetailed) } } }
    @ObservationIgnored private var isSuspended = false { didSet { if isSuspended != oldValue { reschedule(now: !isSuspended) } } }

    @ObservationIgnored private let queue = DispatchQueue(label: "octo.motor", qos: .utility)
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let engine = Engine()

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false),
                               (NSWorkspace.willSleepNotification, true), (NSWorkspace.didWakeNotification, false)] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.isSuspended = asleep })
        }
        observers.append(NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.reschedule()
        })
        reschedule(now: true)
    }

    private func reschedule(now: Bool = false) {
        timer?.cancel()
        timer = nil
        guard !isSuspended else { return }
        // En modo de bajo consumo, la mitad de lecturas.
        let step = isDetailed ? 1 : interval * (ProcessInfo.processInfo.isLowPowerModeEnabled ? 2 : 1)
        let request = Engine.Request(bar: barMetrics, detailed: isDetailed)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        // El margen deja que macOS junte este despertar con otros y el procesador duerma más.
        timer.schedule(deadline: .now() + (now ? 0 : step), repeating: step, leeway: .milliseconds(Int(step * (isDetailed ? 20 : 120))))
        timer.setEventHandler { [weak self, engine] in
            let result = engine.step(request)
            DispatchQueue.main.async { self?.publish(result) }
        }
        self.timer = timer
        timer.resume()
    }

    private func publish(_ result: Engine.Result) {
        history.record(result.reading, metrics: result.metrics)
        if reading != result.reading { reading = result.reading }
        if let apps = result.apps, apps != self.apps { self.apps = apps }
        if let volumes = result.volumes, volumes != self.volumes { self.volumes = volumes }
        if let network = result.network, network != self.network { self.network = network }
        gpuCores = result.gpuCores
        let headline = Headline.make(reading: reading, apps: apps, uptime: ProcessInfo.processInfo.systemUptime)
        if headline != self.headline { self.headline = headline }
        onUpdate?()
    }

    /// Sustituye los datos por otros fijos, para las comprobaciones visuales.
    func inject(reading: Reading, history: History, apps: AppRanking, volumes: [Volume], network: NetworkInfo, gpuCores: Int?) {
        self.history = history
        self.reading = reading
        self.apps = apps
        self.volumes = volumes
        self.network = network
        self.gpuCores = gpuCores
        headline = Headline.make(reading: reading, apps: apps, uptime: 273_600)
    }
}

/// La parte que vive en la cola de fondo. Nadie más la toca.
final class Engine {
    struct Request {
        var bar: Set<Metric>
        var detailed: Bool
    }

    struct Result {
        var reading: Reading
        var metrics: Set<Metric>
        var apps: AppRanking?
        var volumes: [Volume]?
        var network: NetworkInfo?
        var gpuCores: Int?
    }

    private let cpu = CPUSampler(), memory = MemorySampler(), gpu = GPUSampler()
    private let network = NetworkSampler(), disk = DiskSampler(), battery = BatterySampler()
    private let processes = ProcessSampler()
    private lazy var sensors = SensorSampler()
    private lazy var report = IOReportSampler()

    private var reading = Reading()
    private var last: [Job: TimeInterval] = [:]
    private var wasDetailed = false

    private enum Job: Hashable { case metric(Metric), sensors, processes, volumes, networkInfo }

    /// `true` si toca repetir una tarea que se hace cada `period` segundos.
    private func isDue(_ job: Job, every period: TimeInterval, at time: TimeInterval) -> Bool {
        if let previous = last[job], time - previous < period - 0.25 { return false }
        last[job] = time
        return true
    }

    func step(_ request: Request) -> Result {
        let time = ProcessInfo.processInfo.systemUptime
        let detailed = request.detailed
        var metrics: Set<Metric> = []
        // Lo que se ve, a cada paso; lo que no, cada diez segundos para el historial.
        func due(_ metric: Metric, slow: TimeInterval = 10, visible: TimeInterval = 0) -> Bool {
            let period = detailed ? 0 : request.bar.contains(metric) ? visible : slow
            guard isDue(.metric(metric), every: period, at: time) else { return false }
            metrics.insert(metric)
            return true
        }

        reading.time = time
        reading.thermalState = ProcessInfo.processInfo.thermalState
        if due(.cpu) { reading.cpu = cpu.sample(last: reading.cpu) }
        if due(.memory) { reading.memory = memory.sample(last: reading.memory) }
        if due(.gpu) { reading.gpu = gpu.sample() }
        if due(.network) { reading.network = network.sample(time: time) }
        if due(.disk) { reading.disk = disk.sample(time: time) }
        // La temperatura cambia despacio y sus sensores son los más lentos de leer.
        if due(.temperature, visible: 4) {
            reading.temperature = sensors.temperatures(detailed: detailed && isDue(.sensors, every: 2, at: time), previous: reading.temperature)
        }
        if due(.power) { reading.power.system = sensors.systemPower() }
        if isDue(.metric(.battery), every: detailed ? 5 : 20, at: time) {
            reading.battery = battery.sample()
            metrics.insert(.battery)
        }

        if detailed {
            if !wasDetailed { report?.reset() }
            if let extra = report?.sample(time: time) {
                reading.frequency = extra.frequency
                reading.power.gpu = extra.gpuWatts
            }
        }
        var result = Result(reading: reading, metrics: metrics, gpuCores: gpu.coreCount)
        if isDue(.processes, every: detailed ? 2 : 15, at: time) || (detailed && !wasDetailed) {
            result.apps = processes.sample(time: time, cpu: reading.cpu, gpuTimes: detailed ? gpu.processTimes() : [:])
        }
        if detailed {
            if isDue(.volumes, every: 30, at: time) { result.volumes = DiskSampler.volumes() }
            if isDue(.networkInfo, every: 5, at: time) { result.network = NetworkSampler.info() }
        }
        wasDetailed = detailed
        return result
    }
}
