import Foundation
import IOKit

/// Consumo de la GPU y frecuencia real de los núcleos, a través de IOReport.
/// Es la misma fuente que usa `powermetrics`, pero sin pedir la contraseña de administrador.
/// La biblioteca es privada: se carga en caliente y, si algún día falta, esas cifras no aparecen y ya está.
final class IOReportSampler {
    private typealias CopyChannels = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias Merge = @convention(c) (CFMutableDictionary, CFDictionary, CFTypeRef?) -> Void
    private typealias Subscribe = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> OpaquePointer?
    private typealias CreateSamples = @convention(c) (OpaquePointer, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Delta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Text = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias Integer = @convention(c) (CFDictionary, Int32) -> Int64
    private typealias Count = @convention(c) (CFDictionary) -> Int32
    private typealias StateName = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?

    private let createSamples: CreateSamples
    private let delta: Delta
    private let group: Text, name: Text, unit: Text
    private let integer: Integer, residency: Integer
    private let stateCount: Count
    private let stateName: StateName
    private let subscription: OpaquePointer
    private let channels: CFMutableDictionary
    private var previous: (time: TimeInterval, sample: CFDictionary)?

    private let cpuTables: [[Double]]
    private let gpuTables: [[Double]]

    init?() {
        guard let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func symbol<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let copy = symbol("IOReportCopyChannelsInGroup", CopyChannels.self),
              let merge = symbol("IOReportMergeChannels", Merge.self),
              let subscribe = symbol("IOReportCreateSubscription", Subscribe.self),
              let createSamples = symbol("IOReportCreateSamples", CreateSamples.self),
              let delta = symbol("IOReportCreateSamplesDelta", Delta.self),
              let group = symbol("IOReportChannelGetGroup", Text.self),
              let name = symbol("IOReportChannelGetChannelName", Text.self),
              let unit = symbol("IOReportChannelGetUnitLabel", Text.self),
              let integer = symbol("IOReportSimpleGetIntegerValue", Integer.self),
              let stateCount = symbol("IOReportStateGetCount", Count.self),
              let stateName = symbol("IOReportStateGetNameForIndex", StateName.self),
              let residency = symbol("IOReportStateGetResidency", Integer.self),
              let wanted = copy("CPU Stats" as CFString, "CPU Core Performance States" as CFString, 0, 0, 0)?.takeRetainedValue()
        else { return nil }

        if let gpu = copy("GPU Stats" as CFString, "GPU Performance States" as CFString, 0, 0, 0)?.takeRetainedValue() { merge(wanted, gpu, nil) }
        // El grupo de energía trae cientos de canales; solo interesa el de la GPU.
        if let energy = copy("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue() {
            let all = (energy as NSDictionary)["IOReportChannels"] as? [CFDictionary] ?? []
            let gpuOnly = all.filter { name($0)?.takeUnretainedValue() as String? == "GPU Energy" }
            if !gpuOnly.isEmpty {
                (energy as NSMutableDictionary)["IOReportChannels"] = gpuOnly
                merge(wanted, energy, nil)
            }
        }
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard let subscription = subscribe(nil, wanted, &subscribed, 0, nil), let subscribed else { return nil }

        self.createSamples = createSamples
        self.delta = delta
        self.group = group
        self.name = name
        self.unit = unit
        self.integer = integer
        self.stateCount = stateCount
        self.stateName = stateName
        self.residency = residency
        self.subscription = subscription
        channels = subscribed.takeRetainedValue()
        (cpuTables, gpuTables) = Self.frequencyTables()
    }

    /// Al volver a abrir el panel, la primera muestra no debe promediar todo el tiempo que estuvo cerrado.
    func reset() { previous = nil }

    func sample(time: TimeInterval) -> (frequency: FrequencyReading, gpuWatts: Double?)? {
        guard let sample = createSamples(subscription, channels, nil)?.takeRetainedValue() else { return nil }
        defer { previous = (time, sample) }
        guard let previous, time - previous.time > 0.2,
              let difference = delta(previous.sample, sample, nil)?.takeRetainedValue(),
              let list = (difference as NSDictionary)["IOReportChannels"] as? [CFDictionary] else { return nil }

        var watts: Double?
        var gpuFrequency: Double?
        var cores: [String: (weighted: Double, active: Double)] = [:]
        for channel in list {
            let channelName = name(channel)?.takeUnretainedValue() as String? ?? ""
            switch group(channel)?.takeUnretainedValue() as String? ?? "" {
            case "Energy Model":
                let label = (unit(channel)?.takeUnretainedValue() as String? ?? "").trimmingCharacters(in: .whitespaces)
                let units: [String: Double] = ["mJ": 1e-3, "uJ": 1e-6, "nJ": 1e-9]
                let scale = units[label] ?? 0
                watts = Double(integer(channel, 0)) * scale / (time - previous.time)
            case "GPU Stats":
                guard channelName == "GPUPH" else { continue }
                let result = average(channel, tables: gpuTables)
                gpuFrequency = result.active > 0 ? result.weighted / result.active : nil
            case "CPU Stats":
                guard let letter = Self.cluster(channelName) else { continue }
                let result = average(channel, tables: cpuTables)
                let sum = cores[letter] ?? (0, 0)
                cores[letter] = (sum.weighted + result.weighted, sum.active + result.active)
            default: continue
            }
        }
        let clusters = CPUTopology.current.clusters.map { cluster -> Double in
            guard let sum = cores[cluster.letter], sum.active > 0 else { return 0 }
            return sum.weighted / sum.active
        }
        return (FrequencyReading(clusters: clusters, gpu: gpuFrequency), watts)
    }

    /// Frecuencia media de un canal, sin contar el tiempo parado.
    private func average(_ channel: CFDictionary, tables: [[Double]]) -> (weighted: Double, active: Double) {
        var times: [Double] = []
        for index in 0..<stateCount(channel) {
            let state = stateName(channel, index)?.takeUnretainedValue() as String? ?? ""
            if state == "IDLE" || state == "DOWN" || state == "OFF" { continue }
            times.append(Double(residency(channel, index)))
        }
        // Cada tipo de núcleo tiene su tabla; se reconoce porque tiene tantas frecuencias como estados.
        guard let table = tables.first(where: { $0.count == times.count }) else { return (0, 0) }
        return zip(times, table).reduce(into: (0, 0)) { sum, pair in
            sum.0 += pair.0 * pair.1
            sum.1 += pair.0
        }
    }

    /// «PCPU3», «MCPU11» o «ECPU0» → P, M o E.
    static func cluster(_ channel: String) -> String? {
        guard let range = channel.range(of: "CPU"), let letter = channel[..<range.lowerBound].last, "PME".contains(letter) else { return nil }
        return String(letter)
    }

    /// Frecuencias posibles de cada bloque del chip, en MHz.
    private static func frequencyTables() -> (cpu: [[Double]], gpu: [[Double]]) {
        let services = Registry.services("AppleARMIODevice")
        defer { services.forEach { IOObjectRelease($0) } }
        for service in services {
            var name = [CChar](repeating: 0, count: 128)
            guard IORegistryEntryGetName(service, &name) == kIOReturnSuccess, String(cString: name) == "pmgr" else { continue }
            var unmanaged: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let properties = unmanaged?.takeRetainedValue() as? [String: Any] else { continue }
            var cpu: [[Double]] = [], gpu: [[Double]] = []
            for key in properties.keys.sorted() where key.hasPrefix("voltage-states") && key.hasSuffix("-sram") {
                guard let table = (properties[key] as? Data).map(parseTable), let top = table.max() else { continue }
                if top > 2000 { cpu.append(table) } else if top > 300 { gpu.append(table) }
            }
            return (cpu, gpu)
        }
        return ([], [])
    }

    /// Parejas de enteros (frecuencia, voltaje). Según el chip la frecuencia viene en Hz o en kHz.
    static func parseTable(_ data: Data) -> [Double] {
        let values = data.withUnsafeBytes { raw in
            stride(from: 0, to: raw.count - 7, by: 8).map { Double(raw.loadUnaligned(fromByteOffset: $0, as: UInt32.self)) }
        }.filter { $0 > 0 }
        guard let top = values.max() else { return [] }
        return values.map { $0 / (top > 100_000_000 ? 1_000_000 : 1000) }
    }
}
