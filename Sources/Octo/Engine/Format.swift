import Foundation

/// Textos de cada medida. Todo pasa por aquí para que la barra, el panel y los avisos digan lo mismo.
enum Format {
    static var useFahrenheit: Bool { UserDefaults.standard.bool(forKey: "fahrenheit") }

    /// 7 → «7», 12.34 → «12,3», 1234 → «1.234».
    static func number(_ value: Double, decimals: Int = 0) -> String {
        guard value.isFinite else { return "–" }
        let negative = value < 0
        let scale = pow(10, Double(decimals))
        let scaled = (abs(value) * scale).rounded()
        let whole = Int(scaled / scale)
        var digits = String(whole)
        // En español los miles se separan con punto.
        if digits.count > 3 {
            var grouped = ""
            for (offset, digit) in digits.reversed().enumerated() {
                if offset > 0 && offset % 3 == 0 { grouped.append(".") }
                grouped.append(digit)
            }
            digits = String(grouped.reversed())
        }
        if decimals > 0 {
            let fraction = String(Int(scaled) % Int(scale))
            digits += "," + String(repeating: "0", count: decimals - fraction.count) + fraction
        }
        return negative && scaled > 0 ? "-" + digits : digits
    }

    static func percent(_ value: Double) -> String { number(value * 100) + " %" }
    static func tightPercent(_ value: Double) -> String { number(value * 100) + "%" }

    static func temperature(_ celsius: Double?) -> String {
        guard let celsius else { return "–" }
        return number(useFahrenheit ? celsius * 9 / 5 + 32 : celsius) + "°"
    }

    static func watts(_ value: Double?) -> String {
        guard let value else { return "–" }
        return number(value, decimals: abs(value) < 9.95 ? 1 : 0) + " W"
    }

    /// Memoria, en gigas de 1024 como los cuenta macOS.
    static func memory(_ bytes: UInt64) -> String {
        let gigabytes = Double(bytes) / 1_073_741_824
        if gigabytes >= 0.95 { return number(gigabytes, decimals: gigabytes < 9.95 ? 1 : 0) + " GB" }
        return number(Double(bytes) / 1_048_576) + " MB"
    }

    /// Disco y red, en unidades decimales como el Finder.
    static func bytes(_ bytes: Double) -> String {
        let (value, unit) = scaled(bytes)
        return number(value, decimals: decimals(value, unit)) + " " + unit
    }

    static func rate(_ bytesPerSecond: Double) -> String { bytes(bytesPerSecond) + "/s" }

    /// «1,2M», «340K»: cabe bajo un brazo y en la barra de menús.
    static func tightRate(_ bytesPerSecond: Double) -> String {
        let (value, unit) = scaled(bytesPerSecond)
        return number(value, decimals: decimals(value, unit)) + unit.prefix(1)
    }

    private static func scaled(_ bytes: Double) -> (Double, String) {
        var value = max(0, bytes) / 1000
        for unit in ["KB", "MB", "GB"] {
            if value < 999.5 { return (value, unit) }
            value /= 1000
        }
        return (value, "TB")
    }

    private static func decimals(_ value: Double, _ unit: String) -> Int {
        unit != "KB" && value < 9.95 ? 1 : 0
    }

    static func duration(minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        if hours < 24 { return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min" }
        return hours % 24 == 0 ? "\(hours / 24) d" : "\(hours / 24) d \(hours % 24) h"
    }

    static func frequency(_ megahertz: Double) -> String { number(megahertz / 1000, decimals: 1) + " GHz" }
}

extension Reading {
    /// El valor principal de una medida, tal y como se lee bajo su brazo.
    func text(_ metric: Metric, tight: Bool = true) -> String {
        guard isAvailable(metric) else { return "–" }
        switch metric {
        case .cpu: return tight ? Format.tightPercent(cpu.usage) : Format.percent(cpu.usage)
        case .gpu: return tight ? Format.tightPercent(gpu?.usage ?? 0) : Format.percent(gpu?.usage ?? 0)
        case .memory: return tight ? Format.tightPercent(memory.usage) : Format.percent(memory.usage)
        case .temperature: return Format.temperature(temperature.cpu ?? temperature.gpu)
        case .power: return Format.watts(power.system).replacingOccurrences(of: " ", with: tight ? "" : " ")
        case .network: return tight ? Format.tightRate(network.sum) : Format.rate(network.sum)
        case .disk: return tight ? Format.tightRate(disk.sum) : Format.rate(disk.sum)
        case .battery: return tight ? Format.tightPercent(battery?.charge ?? 0) : Format.percent(battery?.charge ?? 0)
        }
    }
}
