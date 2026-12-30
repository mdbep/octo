import AppKit

/// Lo que gasta una app contando todos sus procesos auxiliares.
struct AppUsage: Identifiable, Equatable {
    var id: pid_t
    var name: String
    /// Qué hay dentro, si no es solo la app: «node ×15».
    var detail: String?
    /// La carpeta en la que trabaja, cuando hay otra fila con el mismo nombre.
    var folder: String?
    var path: String?
    var cores = 0.0
    var memory: UInt64 = 0
    var watts = 0.0
    var gpu = 0.0
    var isSystem = false

    static func == (a: AppUsage, b: AppUsage) -> Bool {
        a.id == b.id && a.name == b.name && a.detail == b.detail && a.folder == b.folder && a.cores == b.cores
            && a.memory == b.memory && a.watts == b.watts && a.gpu == b.gpu
    }
}

struct AppRanking: Equatable {
    var byCPU: [AppUsage] = []
    var byMemory: [AppUsage] = []
    var byEnergy: [AppUsage] = []
    var byGPU: [AppUsage] = []
    /// Vatios de CPU de todos los procesos del usuario.
    var totalWatts = 0.0

    func top(for metric: Metric) -> [AppUsage] {
        switch metric {
        case .gpu: byGPU
        case .memory: byMemory
        case .power, .battery: byEnergy
        default: byCPU
        }
    }
}

/// Reparte CPU, memoria, energía y GPU entre las apps. Agrupa cada proceso con la app responsable de él,
/// así que las pestañas de un navegador o los `node` de un editor cuentan como lo que son.
final class ProcessSampler {
    private struct Counters { var cpu: UInt64, children: UInt64, energy: UInt64, started: UInt64, gpu: UInt64, parent: pid_t }
    private struct Identity { var started: UInt64, owner: pid_t, parent: pid_t, name: String }
    private struct Group { var cores = 0.0, watts = 0.0, gpu = 0.0, memory: UInt64 = 0, reaped = 0.0; var members: [(name: String, weight: Double)] = [] }

    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private let responsible: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }

    private var pids = [pid_t](repeating: 0, count: 4096)
    private var previous: [pid_t: Counters] = [:]
    private var previousTime: TimeInterval = 0
    private var previousTicks: UInt64 = 0
    private var identities: [pid_t: Identity] = [:]
    private let secondsPerTick: Double = {
        var timebase = mach_timebase_info()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom) / 1e9
    }()

    /// `cpu` es el uso total del Mac: lo que no gastan los procesos visibles se atribuye al sistema.
    func sample(time: TimeInterval, cpu: CPUReading, gpuTimes: [pid_t: UInt64]) -> AppRanking? {
        let needed = proc_listallpids(nil, 0)
        if Int(needed) + 64 > pids.count { pids = [pid_t](repeating: 0, count: Int(needed) + 512) }
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        guard count > 0 else { return nil }

        let elapsed = time - previousTime
        let ticks = mach_absolute_time()
        var current: [pid_t: Counters] = [:]
        current.reserveCapacity(count)
        var groups: [pid_t: Group] = [:]
        var visibleCores = 0.0

        for pid in pids.prefix(count) where pid > 0 {
            var usage = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            // Los procesos de otros usuarios, como los de root, no se dejan leer.
            guard status == 0 else { continue }
            let identity = identify(pid, started: usage.ri_proc_start_abstime)
            let counters = Counters(cpu: usage.ri_user_time &+ usage.ri_system_time, children: usage.ri_child_user_time &+ usage.ri_child_system_time,
                                    energy: usage.ri_energy_nj, started: usage.ri_proc_start_abstime, gpu: gpuTimes[pid] ?? 0, parent: identity.parent)
            current[pid] = counters
            var group = groups[identity.owner] ?? Group()
            var cores = 0.0
            var old = previous[pid]
            if old?.started != counters.started {
                // Nacido después de la lectura anterior: todo lo que lleva gastado es de este intervalo.
                old = counters.started >= previousTicks
                    ? Counters(cpu: 0, children: 0, energy: 0, started: counters.started, gpu: 0, parent: identity.parent) : nil
            }
            if elapsed > 0, let old {
                cores = Double(counters.cpu &- min(old.cpu, counters.cpu)) * secondsPerTick / elapsed
                group.watts += Double(counters.energy &- min(old.energy, counters.energy)) / 1e9 / elapsed
                group.reaped += Double(counters.children &- min(old.children, counters.children)) * secondsPerTick / elapsed
                if old.gpu > 0, counters.gpu > old.gpu { group.gpu += Double(counters.gpu - old.gpu) / 1e9 / elapsed }
            }
            visibleCores += cores
            group.cores += cores
            group.memory += usage.ri_phys_footprint
            group.members.append((identity.name, cores + Double(usage.ri_phys_footprint) / 1e12))
            groups[identity.owner] = group
        }

        // Un proceso que muere deja su tiempo a su padre. Descontando lo que ya se le había contado en vida
        // queda lo que gastaron los procesos fugaces, que nadie llega a ver: compiladores, pruebas, scripts…
        if elapsed > 0 {
            for (pid, old) in previous where current[pid]?.started != old.started {
                var heir = old.parent
                while heir > 1, current[heir] == nil, let dead = previous[heir] { heir = dead.parent }
                guard current[heir] != nil, let owner = identities[heir]?.owner else { continue }
                groups[owner]?.reaped -= Double(old.cpu &+ old.children) * secondsPerTick / elapsed
            }
            // Nunca más de lo que el Mac ha trabajado de verdad en este intervalo.
            let room = max(0, cpu.usage * Double(cpu.cores.count) - visibleCores)
            let reaped = groups.values.reduce(0) { $0 + max(0, $1.reaped) }
            let share = reaped > room ? room / reaped : 1
            for (owner, group) in groups where group.reaped > 0 {
                groups[owner]?.cores += group.reaped * share
                visibleCores += group.reaped * share
            }
        }

        let isFirst = previous.isEmpty
        previous = current
        previousTime = time
        previousTicks = ticks
        if identities.count > current.count * 2 { identities = identities.filter { current[$0.key] != nil } }
        guard !isFirst else { return nil }

        func top(_ key: (Group) -> Double, atLeast minimum: Double) -> [AppUsage] {
            groups.filter { key($0.value) >= minimum }
                .sorted { (key($0.value), $0.key) > (key($1.value), $1.key) }
                .prefix(5).map { describe($0.key, $0.value) }
        }
        func told(_ apps: [AppUsage]) -> [AppUsage] {
            let names = Dictionary(apps.map { ($0.name, 1) }, uniquingKeysWith: +)
            return apps.map { app in
                guard names[app.name, default: 0] > 1 else { return app }
                var app = app
                app.folder = Self.folder(of: app.id)
                return app
            }
        }
        var ranking = AppRanking()
        ranking.byCPU = told(top({ $0.cores }, atLeast: 0.005))
        ranking.byMemory = told(top({ Double($0.memory) }, atLeast: 1))
        ranking.byEnergy = told(top({ $0.watts }, atLeast: 0.01))
        ranking.byGPU = told(top({ $0.gpu }, atLeast: 0.001))
        ranking.totalWatts = groups.values.reduce(0) { $0 + $1.watts }

        let systemCores = cpu.usage * Double(cpu.cores.count) - visibleCores
        if systemCores > 0.05 {
            let system = AppUsage(id: 0, name: "macOS", detail: "procesos del sistema", path: "/System/Library/CoreServices/Finder.app",
                                  cores: systemCores, isSystem: true)
            let position = ranking.byCPU.firstIndex { $0.cores < systemCores } ?? ranking.byCPU.count
            ranking.byCPU.insert(system, at: position)
            ranking.byCPU = Array(ranking.byCPU.prefix(5))
        }
        return ranking
    }

    private func identify(_ pid: pid_t, started: UInt64) -> Identity {
        // macOS reutiliza los identificadores: la hora de arranque distingue un proceso de otro.
        if let known = identities[pid], known.started == started { return known }
        var owner = responsible?(pid) ?? pid
        if owner <= 0 { owner = pid }
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        let parent = proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size ? pid_t(info.pbsi_ppid) : 0
        let identity = Identity(started: started, owner: owner, parent: parent, name: Self.name(of: pid))
        identities[pid] = identity
        return identity
    }

    private static func name(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        proc_name(pid, &buffer, UInt32(buffer.count))
        let name = String(cString: buffer)
        // El sistema corta los nombres a 32 caracteres; el completo está en la ruta.
        guard name.utf8.count >= 31 else { return shortName(name) }
        let path = Self.path(of: pid)
        return shortName(path.isEmpty ? name : (path as NSString).lastPathComponent)
    }

    /// «com.apple.Virtualization.VirtualMachine» → «VirtualMachine».
    static func shortName(_ name: String) -> String {
        guard name.hasPrefix("com."), let last = name.split(separator: ".").last else { return name }
        return String(last)
    }

    private static func path(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return String(cString: buffer)
    }

    private var descriptions: [pid_t: (started: UInt64, name: String, path: String?)] = [:]

    private func describe(_ pid: pid_t, _ group: Group) -> AppUsage {
        let started = identities[pid]?.started ?? 0
        if descriptions[pid]?.started != started {
            let path = Self.path(of: pid)
            let bundle = Self.outermostApp(path)
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName
                ?? bundle.map { FileManager.default.displayName(atPath: $0).replacingOccurrences(of: ".app", with: "") }
                ?? (path as NSString).lastPathComponent
            descriptions[pid] = (started, name.isEmpty ? "Proceso \(pid)" : name, bundle ?? (path.isEmpty ? nil : path))
        }
        let known = descriptions[pid]!
        return AppUsage(id: pid, name: known.name, detail: Self.summary(group.members, app: known.name), path: known.path,
                        cores: group.cores, memory: group.memory, watts: group.watts, gpu: group.gpu)
    }

    /// Resume los procesos de una app por el que más pesa: «node ×15». `nil` si no aporta nada al nombre.
    static func summary(_ members: [(name: String, weight: Double)], app: String) -> String? {
        guard members.count > 1 else { return nil }
        var weights: [String: (weight: Double, count: Int)] = [:]
        for member in members {
            let sum = weights[member.name] ?? (0, 0)
            weights[member.name] = (sum.weight + member.weight, sum.count + 1)
        }
        guard let heaviest = weights.max(by: { ($0.value.weight, $1.key) < ($1.value.weight, $0.key) }) else { return nil }
        if heaviest.key.lowercased().hasPrefix(app.lowercased()) || heaviest.key.isEmpty { return "\(members.count) procesos" }
        return heaviest.value.count > 1 ? "\(heaviest.key) ×\(heaviest.value.count)" : heaviest.key
    }

    /// La carpeta en la que trabaja un proceso: distingue dos sesiones de la misma herramienta.
    static func folder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        return path.isEmpty || path == "/" || path == NSHomeDirectory() ? nil : (path as NSString).lastPathComponent
    }

    /// «/Applications/Xcode.app/…/Simulator.app/…» → «/Applications/Xcode.app».
    static func outermostApp(_ path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }
}
