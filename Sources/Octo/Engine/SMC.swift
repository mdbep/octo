import Foundation
import IOKit

/// Lector del SMC, el chip que gobierna sensores, ventiladores y alimentación. Solo lee: nunca escribe.
final class SMC {
    struct Key: Equatable {
        let code: UInt32
        fileprivate let size: UInt32
        fileprivate let type: UInt32
        var name: String { SMC.string(code) }
    }

    // Misma disposición en memoria que la estructura del controlador AppleSMC (80 bytes).
    private struct Version { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0; var release: UInt16 = 0 }
    private struct PowerLimit { var version: UInt16 = 0, length: UInt16 = 0; var cpu: UInt32 = 0, gpu: UInt32 = 0, memory: UInt32 = 0 }
    private struct KeyInfo { var size: UInt32 = 0, type: UInt32 = 0; var attributes: UInt8 = 0, pad1: UInt8 = 0, pad2: UInt8 = 0, pad3: UInt8 = 0 }
    private struct Message {
        var key: UInt32 = 0
        var version = Version()
        var limit = PowerLimit()
        var info = KeyInfo()
        var result: UInt8 = 0, status: UInt8 = 0, command: UInt8 = 0
        var index: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    private var connection: io_connect_t = 0

    init?() {
        guard MemoryLayout<Message>.stride == 80 else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
    }

    deinit { IOServiceClose(connection) }

    func key(_ name: String) -> Key? { key(Self.code(name)) }

    private func key(_ code: UInt32) -> Key? {
        var message = Message()
        message.key = code
        message.command = 9
        guard let info = call(&message)?.info, info.size > 0 else { return nil }
        return Key(code: code, size: info.size, type: info.type)
    }

    func read(_ key: Key?) -> Double? {
        guard let key else { return nil }
        var message = Message()
        message.key = key.code
        message.info.size = key.size
        message.command = 5
        guard let output = call(&message) else { return nil }
        return withUnsafeBytes(of: output.bytes) { raw in
            switch Self.string(key.type) {
            case "flt ": Double(raw.loadUnaligned(as: Float.self))
            case "ui8 ": Double(raw[0])
            case "ui16": Double(UInt16(raw[0]) << 8 | UInt16(raw[1]))
            case "ui32": Double(raw.loadUnaligned(as: UInt32.self).bigEndian)
            case "sp78": Double(Int16(bitPattern: UInt16(raw[0]) << 8 | UInt16(raw[1]))) / 256
            case "fpe2": Double(UInt16(raw[0]) << 8 | UInt16(raw[1])) / 4
            default: nil
            }
        }
    }

    /// Nombres de todas las claves que empiezan por `prefix`. Las claves están ordenadas,
    /// así que basta una búsqueda binaria en vez de recorrer las casi cuatro mil.
    func names(prefix: Character) -> [String] {
        guard let count = read(key("#KEY")).map(Int.init), count > 0 else { return [] }
        let letter = UInt32(prefix.asciiValue ?? 0)
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            guard let code = code(at: middle) else { return [] }
            if code >> 24 < letter { low = middle + 1 } else { high = middle }
        }
        var names: [String] = []
        while low < count, let code = code(at: low), code >> 24 == letter {
            names.append(Self.string(code))
            low += 1
        }
        return names
    }

    private func code(at index: Int) -> UInt32? {
        var message = Message()
        message.command = 8
        message.index = UInt32(index)
        return call(&message)?.key
    }

    private func call(_ input: inout Message) -> Message? {
        var output = Message()
        var size = MemoryLayout<Message>.stride
        let status = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<Message>.stride, &output, &size)
        return status == kIOReturnSuccess && output.result == 0 ? output : nil
    }

    private static func code(_ name: String) -> UInt32 { name.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private static func string(_ code: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
    }
}

/// Temperaturas, ventiladores y consumo total, leídos del SMC.
final class SensorSampler {
    private let smc = SMC()
    private var cpuKeys: [SMC.Key] = []
    private var gpuKeys: [SMC.Key] = []
    private var ssd: SMC.Key?
    private var battery: SMC.Key?
    private var wifi: SMC.Key?
    private var power: SMC.Key?
    private var fanKeys: [(actual: SMC.Key, min: Double, max: Double)] = []

    /// Descubrir los sensores cuesta unas décimas: la lista se guarda por modelo y versión de macOS.
    init(defaults: UserDefaults = .standard) {
        guard let smc else { return }
        let signature = Sysctl.string("hw.model") + "/" + Sysctl.string("kern.osversion")
        var names = defaults.stringArray(forKey: "smc.temperatures") ?? []
        if names.isEmpty || defaults.string(forKey: "smc.signature") != signature {
            names = smc.names(prefix: "T").filter { name in
                guard ["Tp", "Te", "Tg"].contains(name.prefix(2)), let value = smc.read(smc.key(name)) else { return false }
                return Self.plausible(value) != nil
            }
            defaults.set(names, forKey: "smc.temperatures")
            defaults.set(signature, forKey: "smc.signature")
        }
        cpuKeys = names.filter { !$0.hasPrefix("Tg") }.compactMap(smc.key)
        // La GPU tiene decenas de sensores casi idénticos: con una muestra repartida basta.
        let gpuNames = names.filter { $0.hasPrefix("Tg") }
        let step = max(1, gpuNames.count / 8)
        gpuKeys = stride(from: 0, to: gpuNames.count, by: step).compactMap { smc.key(gpuNames[$0]) }

        ssd = smc.key("TH0x")
        battery = smc.key("TB0T")
        wifi = smc.key("TW0P")
        power = smc.key("PSTR")
        let fans = Int(smc.read(smc.key("FNum")) ?? 0)
        for index in 0..<min(fans, 8) {
            guard let actual = smc.key("F\(index)Ac") else { continue }
            fanKeys.append((actual, smc.read(smc.key("F\(index)Mn")) ?? 0, smc.read(smc.key("F\(index)Mx")) ?? 6000))
        }
    }

    /// Con `detailed` se leen también los sensores que solo aparecen en el panel.
    func temperatures(detailed: Bool, previous: TemperatureReading) -> TemperatureReading {
        guard let smc else { return previous }
        var reading = previous
        let cpu = cpuKeys.compactMap { smc.read($0).flatMap(Self.plausible) }
        reading.cpu = Self.average(cpu)
        reading.cpuHottest = cpu.max()
        guard detailed || previous.gpu == nil else { return reading }
        reading.gpu = Self.average(gpuKeys.compactMap { smc.read($0).flatMap(Self.plausible) })
        reading.ssd = smc.read(ssd).flatMap(Self.plausible)
        reading.battery = smc.read(battery).flatMap(Self.plausible)
        reading.wifi = smc.read(wifi).flatMap(Self.plausible)
        reading.fans = fanKeys.enumerated().map { index, fan in
            Fan(id: index, rpm: max(0, smc.read(fan.actual) ?? 0), min: fan.min, max: fan.max,
                name: fanKeys.count == 2 ? (index == 0 ? "Ventilador izquierdo" : "Ventilador derecho")
                    : fanKeys.count == 1 ? "Ventilador" : "Ventilador \(index + 1)")
        }
        return reading
    }

    func systemPower() -> Double? {
        guard let watts = smc?.read(power), watts > 0, watts < 1000 else { return nil }
        return watts
    }

    /// Los sensores apagados devuelven ceros o valores absurdos.
    static func plausible(_ celsius: Double) -> Double? { (5...130).contains(celsius) ? celsius : nil }

    private static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}
