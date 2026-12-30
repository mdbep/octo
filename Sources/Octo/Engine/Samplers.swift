import Foundation
import IOKit
import IOKit.ps
import SystemConfiguration

enum Sysctl {
    static func string(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return "" }
        return String(cString: buffer)
    }

    static func value<T: FixedWidthInteger>(_ name: String, as type: T.Type = T.self) -> T? {
        var value: T = 0
        var size = MemoryLayout<T>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }
}

/// Cómo se reparten los núcleos: qué grupos hay, cómo los llama Apple y qué núcleos tiene cada uno.
struct CPUTopology: Equatable {
    struct Cluster: Equatable, Identifiable {
        var id: Int
        var name: String
        var cores: [Int]
        /// Letra con la que el sistema marca estos núcleos: P, M o E.
        var letter: String
    }

    var clusters: [Cluster]
    var chip: String
    var coreCount: Int { clusters.reduce(0) { $0 + $1.cores.count } }

    static let current = detect()

    private static func detect() -> CPUTopology {
        let chip = Sysctl.string("machdep.cpu.brand_string")
        let count = Int(Sysctl.value("hw.logicalcpu", as: Int32.self) ?? 1)
        var byLetter: [String: [Int]] = [:]
        let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        if cpus != 0 {
            defer { IOObjectRelease(cpus) }
            var iterator: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(cpus, "IODeviceTree", &iterator) == kIOReturnSuccess {
                defer { IOObjectRelease(iterator) }
                while case let entry = IOIteratorNext(iterator), entry != 0 {
                    defer { IOObjectRelease(entry) }
                    guard let index = Registry.property(entry, "logical-cpu-id") as? Int, index < count,
                          let data = Registry.property(entry, "cluster-type") as? Data else { continue }
                    let letter = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
                    byLetter[letter, default: []].append(index)
                }
            }
        }
        guard byLetter.values.reduce(0, { $0 + $1.count }) == count else {
            return CPUTopology(clusters: [Cluster(id: 0, name: "Núcleos", cores: Array(0..<count), letter: "P")], chip: chip)
        }
        // macOS numera los niveles del más rápido al más eficiente, igual que P, M y E.
        let rank = ["P": 0, "M": 1, "E": 2]
        let letters = byLetter.keys.sorted { (rank[$0] ?? 9, $0) < (rank[$1] ?? 9, $1) }
        return CPUTopology(clusters: letters.enumerated().map { level, letter in
            Cluster(id: level, name: localized(Sysctl.string("hw.perflevel\(level).name"), letter: letter),
                    cores: byLetter[letter]!.sorted(), letter: letter)
        }, chip: chip)
    }

    private static func localized(_ name: String, letter: String) -> String {
        switch name {
        case "Super": "Súper"
        case "Performance": "Rendimiento"
        case "Efficiency": "Eficiencia"
        case "": letter == "E" ? "Eficiencia" : "Rendimiento"
        default: name
        }
    }
}

enum Registry {
    static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func services(_ className: String) -> [io_registry_entry_t] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == kIOReturnSuccess else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [io_registry_entry_t] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 { result.append(entry) }
        return result
    }
}

// MARK: - CPU

final class CPUSampler {
    private var previous: [UInt32] = []

    func sample(last: CPUReading) -> CPUReading {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS, let info else { return last }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        let ticks = (0..<Int(infoCount)).map { UInt32(bitPattern: info[$0]) }
        defer { previous = ticks }
        guard previous.count == ticks.count else { return last }

        let states = Int(CPU_STATE_MAX)
        var reading = CPUReading()
        var user = 0.0, system = 0.0, total = 0.0
        reading.cores = (0..<Int(count)).map { core in
            func delta(_ state: Int32) -> Double {
                let index = core * states + Int(state)
                return Double(ticks[index] &- previous[index])
            }
            let coreUser = delta(CPU_STATE_USER) + delta(CPU_STATE_NICE)
            let coreSystem = delta(CPU_STATE_SYSTEM)
            let coreTotal = coreUser + coreSystem + delta(CPU_STATE_IDLE)
            user += coreUser
            system += coreSystem
            total += coreTotal
            return coreTotal > 0 ? (coreUser + coreSystem) / coreTotal : 0
        }
        // Dos lecturas casi seguidas pueden caer en el mismo tic: mejor repetir la anterior que decir 0 %.
        guard total > 0 else { return last }
        reading.user = user / total
        reading.system = system / total
        reading.usage = reading.user + reading.system
        var loads = [0.0, 0.0, 0.0]
        getloadavg(&loads, 3)
        reading.load1 = loads[0]
        return reading
    }

    private let host = mach_host_self()
}

// MARK: - Memoria

final class MemorySampler {
    private let host = mach_host_self()
    private let total = Sysctl.value("hw.memsize", as: UInt64.self) ?? 1
    private let page = UInt64(vm_kernel_page_size)

    func sample(last: MemoryReading) -> MemoryReading {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard status == KERN_SUCCESS else { return last }
        let purgeable = UInt64(stats.purgeable_count), anonymous = UInt64(stats.internal_page_count)
        var reading = MemoryReading(total: total)
        // Las mismas cuentas que el Monitor de Actividad.
        reading.app = (anonymous > purgeable ? anonymous - purgeable : 0) * page
        reading.wired = UInt64(stats.wire_count) * page
        reading.compressed = UInt64(stats.compressor_page_count) * page
        reading.cached = (UInt64(stats.external_page_count) + purgeable) * page
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { reading.swap = swap.xsu_used }
        let level = Sysctl.value("kern.memorystatus_vm_pressure_level", as: Int32.self) ?? 1
        reading.pressure = MemoryReading.Pressure(rawValue: Int(level)) ?? .normal
        return reading
    }
}

// MARK: - GPU

final class GPUSampler {
    private let accelerators = Registry.services("IOAccelerator")
    let coreCount: Int?

    init() { coreCount = accelerators.first.flatMap { Registry.property($0, "gpu-core-count") as? Int } }
    deinit { accelerators.forEach { IOObjectRelease($0) } }

    func sample() -> GPUReading? {
        for accelerator in accelerators {
            guard let stats = Registry.property(accelerator, "PerformanceStatistics") as? [String: Any],
                  let usage = (stats["Device Utilization %"] ?? stats["GPU Activity(%)"]) as? Int else { continue }
            return GPUReading(usage: Scale.clamp(Double(usage) / 100),
                              memory: (stats["In use system memory"] as? NSNumber)?.uint64Value ?? 0)
        }
        return nil
    }

    /// Tiempo de GPU acumulado por proceso, en nanosegundos.
    func processTimes() -> [pid_t: UInt64] {
        var times: [pid_t: UInt64] = [:]
        for accelerator in accelerators {
            var iterator: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &iterator) == kIOReturnSuccess else { continue }
            defer { IOObjectRelease(iterator) }
            while case let client = IOIteratorNext(iterator), client != 0 {
                defer { IOObjectRelease(client) }
                guard let usage = Registry.property(client, "AppUsage") as? [[String: Any]], !usage.isEmpty,
                      let creator = Registry.property(client, "IOUserClientCreator") as? String,
                      let pid = Self.pid(creator) else { continue }
                times[pid, default: 0] += usage.reduce(0) { $0 + (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0) }
            }
        }
        return times
    }

    /// «pid 481, WindowServer» → 481.
    static func pid(_ creator: String) -> pid_t? {
        guard creator.hasPrefix("pid ") else { return nil }
        return pid_t(creator.dropFirst(4).prefix { $0.isNumber })
    }
}

// MARK: - Red y disco

/// Convierte contadores acumulados en bytes por segundo.
struct RateMeter {
    private var last: (time: TimeInterval, input: UInt64, output: UInt64)?
    private var origin: (input: UInt64, output: UInt64)?

    mutating func update(time: TimeInterval, input: UInt64, output: UInt64) -> ThroughputReading {
        var reading = ThroughputReading()
        let start = origin ?? (input, output)
        origin = start
        // Si un contador retrocede (se quita un disco o una interfaz) esa muestra no cuenta.
        if let last, time > last.time {
            reading.input = input >= last.input ? Double(input - last.input) / (time - last.time) : 0
            reading.output = output >= last.output ? Double(output - last.output) / (time - last.time) : 0
        }
        last = (time, input, output)
        reading.totalInput = input >= start.input ? input - start.input : 0
        reading.totalOutput = output >= start.output ? output - start.output : 0
        return reading
    }
}

final class NetworkSampler {
    private var meter = RateMeter()
    private var buffer: [UInt8] = []

    func sample(time: TimeInterval) -> ThroughputReading {
        let (input, output) = counters()
        return meter.update(time: time, input: input, output: output)
    }

    /// Suma las interfaces físicas (en0, en1…). Las VPN y los puentes ya viajan por ellas y contarían doble.
    func counters() -> (UInt64, UInt64) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0 else { return (0, 0) }
        if buffer.count < size { buffer = [UInt8](repeating: 0, count: size + 4096) }
        size = buffer.count
        guard sysctl(&mib, 6, &buffer, &size, nil, 0) == 0 else { return (0, 0) }
        var input: UInt64 = 0, output: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= size {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= size {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if isPhysical(message.ifm_index) {
                        input += message.ifm_data.ifi_ibytes
                        output += message.ifm_data.ifi_obytes
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return (input, output)
    }

    private var physical: [UInt16: Bool] = [:]

    private func isPhysical(_ index: UInt16) -> Bool {
        if let known = physical[index] { return known }
        var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
        guard if_indextoname(UInt32(index), &name) != nil else { return false }
        let result = String(cString: name).hasPrefix("en")
        physical[index] = result
        return result
    }

    static func info() -> NetworkInfo {
        guard let store = SCDynamicStoreCreate(nil, "Octo" as CFString, nil, nil),
              let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let interface = global["PrimaryInterface"] as? String else { return NetworkInfo() }
        var info = NetworkInfo(interface: interface)
        if let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface],
           let match = all.first(where: { SCNetworkInterfaceGetBSDName($0) as String? == interface }) {
            info.name = SCNetworkInterfaceGetLocalizedDisplayName(match) as String?
        } else if interface.hasPrefix("utun") {
            info.name = "VPN"
        }
        if let ipv4 = SCDynamicStoreCopyValue(store, "State:/Network/Interface/\(interface)/IPv4" as CFString) as? [String: Any] {
            info.address = (ipv4["Addresses"] as? [String])?.first
        }
        return info
    }
}

final class DiskSampler {
    private var meter = RateMeter()
    private var drivers: [io_registry_entry_t] = []
    private var age = 0

    deinit { drivers.forEach { IOObjectRelease($0) } }

    func sample(time: TimeInterval) -> ThroughputReading {
        // La lista de discos se rehace de vez en cuando, por si se conecta uno.
        if age % 30 == 0 {
            drivers.forEach { IOObjectRelease($0) }
            drivers = Registry.services("IOBlockStorageDriver").filter { driver in
                guard !Self.isVirtual(driver) else { IOObjectRelease(driver); return false }
                return true
            }
        }
        age += 1
        var read: UInt64 = 0, written: UInt64 = 0
        for driver in drivers {
            guard let stats = Registry.property(driver, "Statistics") as? [String: Any] else { continue }
            read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            written += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return meter.update(time: time, input: read, output: written)
    }

    /// Una imagen de disco montada lee del disco real: contarla sería sumar dos veces.
    private static func isVirtual(_ driver: io_registry_entry_t) -> Bool {
        let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        let protocolInfo = IORegistryEntrySearchCFProperty(driver, kIOServicePlane, "Protocol Characteristics" as CFString,
                                                           kCFAllocatorDefault, options) as? [String: Any]
        return protocolInfo?["Physical Interconnect"] as? String == "Virtual Interface"
    }

    static func volumes() -> [Volume] {
        let keys: Set<URLResourceKey> = [.volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey, .volumeIsBrowsableKey, .volumeIsReadOnlyKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys), values.volumeIsBrowsable == true,
                  let total = values.volumeTotalCapacity, total > 0 else { return nil }
            let isRoot = url.path == "/"
            guard isRoot || values.volumeIsReadOnly != true else { return nil }
            let important = values.volumeAvailableCapacityForImportantUsage ?? 0
            let free = important > 0 ? important : Int64(values.volumeAvailableCapacity ?? 0)
            return Volume(id: url.path, name: values.volumeLocalizedName ?? url.lastPathComponent, total: Int64(total), free: free)
        }
    }
}

// MARK: - Batería

final class BatterySampler {
    private let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    deinit { if service != 0 { IOObjectRelease(service) } }

    func sample() -> BatteryReading? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = info[kIOPSCurrentCapacityKey] as? Int, let maximum = info[kIOPSMaxCapacityKey] as? Int, maximum > 0
            else { continue }
            var reading = BatteryReading(charge: Scale.clamp(Double(current) / Double(maximum)))
            reading.isCharging = info[kIOPSIsChargingKey] as? Bool ?? false
            reading.isPluggedIn = info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let minutes = info[reading.isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int ?? -1
            reading.minutes = minutes > 0 ? minutes : nil
            addDetails(to: &reading)
            return reading
        }
        return nil
    }

    private func addDetails(to reading: inout BatteryReading) {
        guard service != 0 else { return }
        reading.cycles = Registry.property(service, "CycleCount") as? Int
        let nested = Registry.property(service, "BatteryData") as? [String: Any]
        let design = (Registry.property(service, "DesignCapacity") ?? nested?["DesignCapacity"]) as? Int
        let nominal = (Registry.property(service, "NominalChargeCapacity") ?? nested?["NominalChargeCapacity"]) as? Int
        if let design, let nominal, design > 0 { reading.health = min(1, Double(nominal) / Double(design)) }
        // La corriente llega como entero sin signo aunque sea negativa.
        if let amperage = Registry.property(service, "InstantAmperage") as? NSNumber,
           let voltage = Registry.property(service, "Voltage") as? NSNumber {
            reading.watts = Double(amperage.int64Value) * voltage.doubleValue / 1_000_000
        }
        if reading.isPluggedIn, let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
            reading.adapterWatts = adapter[kIOPSPowerAdapterWattsKey] as? Int
        }
    }
}
