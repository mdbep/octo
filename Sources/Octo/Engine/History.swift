import Foundation

/// Serie temporal de tamaño fijo: guarda hasta una hora sin reservar memoria nueva en cada muestra.
struct Series {
    static let capacity = 3600
    private var times = [Double](repeating: 0, count: capacity)
    private var values = [Float](repeating: 0, count: capacity)
    private var head = 0
    private(set) var count = 0

    mutating func append(_ value: Double, at time: TimeInterval) {
        times[head] = time
        values[head] = Float(value)
        head = (head + 1) % Self.capacity
        count = min(count + 1, Self.capacity)
    }

    var last: Double? { count > 0 ? Double(values[(head - 1 + Self.capacity) % Self.capacity]) : nil }

    struct Point: Equatable {
        /// Posición en la ventana: 0 es el principio, 1 es ahora. El primer punto puede caer un poco antes.
        var x: Double
        var value: Double
    }

    /// Puntos de los últimos `window` segundos. Si hay más de `buckets`, se promedian por tramos.
    func points(now: TimeInterval, window: TimeInterval, buckets: Int = 120) -> [Point] {
        guard count > 0, window > 0 else { return [] }
        let start = now - window
        // Los tramos se anclan al reloj y no a la ventana; si no, la curva temblaría al avanzar.
        let width = window / Double(buckets)
        var result: [Point] = []
        var bucket = -Double.infinity, sum = 0.0, items = 0.0, latest = 0.0
        func flush() {
            guard items > 0 else { return }
            result.append(Point(x: min(1, (latest - start) / window), value: sum / items))
        }
        for offset in 0..<count {
            let index = (head - count + offset + Self.capacity) % Self.capacity
            // Un tramo de más por la izquierda, para que la línea entre desde el borde.
            guard times[index] >= start - width * 2 else { continue }
            let current = (times[index] / width).rounded(.down)
            if current != bucket {
                flush()
                bucket = current
                sum = 0
                items = 0
            }
            sum += Double(values[index])
            items += 1
            latest = times[index]
        }
        flush()
        return result
    }

    /// Los últimos valores, del más antiguo al más reciente (para las gráficas de la barra de menús).
    func tail(_ amount: Int) -> [Double] {
        let amount = min(amount, count)
        return (0..<amount).map { Double(values[(head - amount + $0 + Self.capacity) % Self.capacity]) }
    }
}

struct History {
    private(set) var levels: [Metric: Series] = Dictionary(uniqueKeysWithValues: Metric.allCases.map { ($0, Series()) })
    private(set) var networkIn = Series(), networkOut = Series()
    private(set) var diskIn = Series(), diskOut = Series()

    /// `metrics` son las medidas que se han leído de verdad en esta vuelta.
    mutating func record(_ reading: Reading, metrics: Set<Metric>) {
        for metric in metrics where reading.isAvailable(metric) {
            levels[metric]!.append(raw(reading, metric), at: reading.time)
        }
        if metrics.contains(.network) {
            networkIn.append(reading.network.input, at: reading.time)
            networkOut.append(reading.network.output, at: reading.time)
        }
        if metrics.contains(.disk) {
            diskIn.append(reading.disk.input, at: reading.time)
            diskOut.append(reading.disk.output, at: reading.time)
        }
    }

    subscript(metric: Metric) -> Series { levels[metric]! }

    /// Porcentajes de 0 a 1; temperatura en grados, energía en vatios y tráfico en bytes por segundo.
    private func raw(_ reading: Reading, _ metric: Metric) -> Double {
        switch metric {
        case .temperature: reading.temperature.cpu ?? reading.temperature.gpu ?? 0
        case .power: reading.power.system ?? 0
        case .network: reading.network.sum
        case .disk: reading.disk.sum
        default: reading.level(metric)
        }
    }
}
