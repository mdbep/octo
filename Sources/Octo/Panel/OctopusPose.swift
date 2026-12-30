import CoreGraphics
import Foundation
import simd

/// Muelle amortiguado: da peso a todo lo que se mueve.
struct Spring {
    var value: Double
    var target: Double
    var velocity = 0.0
    var stiffness = 120.0
    var damping = 16.0

    init(_ value: Double, stiffness: Double = 120, damping: Double = 16) {
        self.value = value
        target = value
        self.stiffness = stiffness
        self.damping = damping
    }

    mutating func step(_ dt: Double) {
        // Pasos cortos: el muelle no se descontrola aunque se pierda algún fotograma.
        var remaining = min(dt, 0.1)
        while remaining > 0 {
            let slice = min(remaining, 1.0 / 120)
            velocity += ((target - value) * stiffness - velocity * damping) * slice
            value += velocity * slice
            remaining -= slice
        }
    }

    mutating func settle() { value = target; velocity = 0 }
    var isResting: Bool { abs(target - value) < 0.0005 && abs(velocity) < 0.0005 }
}

/// La postura del pulpo: a partir del nivel de cada brazo calcula por dónde pasa y qué ventosas enciende.
struct OctopusPose {
    static let size = CGSize(width: 384, height: 214)
    static let armCount = 8
    static let pointCount = 26
    static let suckerCount = 8
    /// Punto del que cuelgan los números.
    static let tipY = 200.0

    struct ArmState {
        var level = Spring(0, stiffness: 60, damping: 13)
        var highlight = Spring(0, stiffness: 260, damping: 24)
        var flush = Spring(0, stiffness: 30, damping: 11)
        var isAvailable = true
    }

    var arms = [ArmState](repeating: ArmState(), count: armCount)
    var heat = Spring(0, stiffness: 14, damping: 8)
    var lid = Spring(0.35, stiffness: 90, damping: 16)
    var frown = Spring(0, stiffness: 60, damping: 14)
    var lookX = Spring(0, stiffness: 160, damping: 22)
    var lookY = Spring(0, stiffness: 160, damping: 22)
    var blink = 0.0
    var phase = 0.0
    var time = 0.0
    private var nextBlink = 2.5

    static func column(_ index: Int) -> Double { size.width * (Double(index) + 0.5) / Double(armCount) }

    mutating func update(reading: Reading, selected: Metric?, hovered: Metric?) {
        for (index, metric) in Metric.allCases.enumerated() {
            let severity = reading.severity(metric)
            arms[index].level.target = reading.level(metric)
            arms[index].highlight.target = metric == hovered ? 1 : metric == selected ? 0.6 : 0
            arms[index].flush.target = severity == .high ? 1 : severity == .busy ? 0.55 : 0
            arms[index].isAvailable = reading.isAvailable(metric)
        }
        let worst = Metric.allCases.map(reading.severity).max() ?? .calm
        heat.target = Scale.clamp(((reading.temperature.cpu ?? 45) - 56) / 40)
        // Los párpados cuentan el ánimo: adormilado en calma, ojos como platos con mucha carga.
        lid.target = worst == .high ? 0.24 : reading.cpu.usage < 0.03 ? 0.6 : 0.32 - reading.cpu.usage * 0.3
        frown.target = worst == .high ? 1 : worst == .busy ? 0.4 : 0
    }

    mutating func advance(_ dt: Double) {
        time += dt
        for index in arms.indices {
            arms[index].level.step(dt)
            arms[index].highlight.step(dt)
            arms[index].flush.step(dt)
        }
        // El vaivén se acelera con el trabajo: un Mac ocupado se nota sin leer un solo número.
        phase += dt * (0.55 + 1.5 * arms[0].level.value)
        heat.step(dt); lid.step(dt); frown.step(dt); lookX.step(dt); lookY.step(dt)
        let sinceBlink = time - nextBlink
        blink = sinceBlink > 0 ? max(0, 1 - abs(sinceBlink - 0.08) / 0.08) : 0
        if sinceBlink > 0.16 { nextBlink = time + 2.4 + 4 * Double.random(in: 0...1) }
    }

    mutating func settle() {
        for index in arms.indices {
            arms[index].level.settle(); arms[index].highlight.settle(); arms[index].flush.settle()
        }
        heat.settle(); lid.settle(); frown.settle(); lookX.settle(); lookY.settle()
    }

    // MARK: Forma

    struct ArmShape {
        /// x, y, radio y posición a lo largo del brazo (0 en la cabeza, 1 en la punta).
        var points: [SIMD4<Float>]
        var suckers: [SIMD4<Float>]
        var bounds: SIMD4<Float>
    }

    var headCenter: CGPoint {
        CGPoint(x: Self.size.width / 2 + sin(phase * 0.8) * 1.6, y: 68 + sin(phase * 1.3) * 1.4)
    }

    func shape(_ index: Int) -> ArmShape {
        let arm = arms[index]
        let side = index < 4 ? -1.0 : 1.0
        // 0 el brazo más cercano al centro, 3 el más alejado.
        let rank = Double(index < 4 ? 3 - index : index - 4)
        let center = headCenter
        let column = Self.column(index)
        let lift = arm.highlight.value * 3

        let root = SIMD2(center.x + side * (8 + rank * 9), center.y + 38 - rank * rank * 1.3)
        let tip = SIMD2(column, Self.tipY - lift)
        // Los brazos de fuera salen como hombros y luego caen; así todos cuelgan rectos sobre su número.
        let shoulder = SIMD2(root.x + (column - root.x) * (0.42 + rank * 0.09), root.y + 16 - rank * 5)
        let elbow = SIMD2(column + side * (3 + rank * 2), root.y + 34 + rank * 5)

        let steps = Self.pointCount - 5
        var spine: [SIMD2<Double>] = []
        for step in 0...steps {
            let t = Double(step) / Double(steps), u = 1 - t
            let a = root * (u * u * u), b = shoulder * (3 * u * u * t)
            let c = elbow * (3 * u * t * t), d = tip * (t * t * t)
            var point = a + b + c + d
            // Vaivén: nulo en la raíz y muy leve en la punta, que debe seguir encima de su etiqueta.
            let swing = sin(phase * 1.7 + Double(index) * 1.15 - t * 4.2)
            point.x += swing * (2.4 + arm.level.value * 1.8) * t * (1.25 - t)
            spine.append(point)
        }
        // La punta se enrosca un poco hacia fuera.
        let curl = side * (1 + 0.25 * sin(phase * 1.1 + Double(index)))
        var direction = simd_normalize(spine[steps] - spine[steps - 1])
        for step in 1...4 {
            let angle = curl * (0.16 + Double(step) * 0.10)
            direction = SIMD2(direction.x * cos(angle) + direction.y * sin(angle), direction.y * cos(angle) - direction.x * sin(angle))
            spine.append(spine.last! + direction * 3.4)
        }

        var lengths = [0.0]
        for index in 1..<spine.count { lengths.append(lengths[index - 1] + simd_distance(spine[index], spine[index - 1])) }
        let total = lengths.last!
        func radius(_ s: Double) -> Double { 0.9 + 10.6 * pow(1 - s, 0.58) }
        let points = zip(spine, lengths).map { point, length in
            SIMD4(Float(point.x), Float(point.y), Float(radius(length / total)), Float(length / total))
        }

        // Ventosas a distancia fija de la punta, para que todos los brazos se lean como la misma escala.
        let tipLength = lengths[steps]
        let suckers = (0..<Self.suckerCount).map { k -> SIMD4<Float> in
            let target = tipLength - 2 - Double(k) * 11.6
            var segment = lengths.lastIndex { $0 <= target } ?? 0
            segment = min(segment, spine.count - 2)
            let t = (target - lengths[segment]) / max(0.001, lengths[segment + 1] - lengths[segment])
            let position = spine[segment] + (spine[segment + 1] - spine[segment]) * t
            let lit = Scale.clamp(arm.level.value * Double(Self.suckerCount) - Double(k))
            return SIMD4(Float(position.x), Float(position.y), Float(min(5.2, radius(target / total) * 0.64)), arm.isAvailable ? Float(lit) : 0)
        }

        // Margen para la sombra de contacto y la membrana que lo une a la cabeza.
        let xs = points.map(\.x), ys = points.map(\.y), margin: Float = 20
        let bounds = SIMD4(xs.min()! - margin, ys.min()! - margin * 2, xs.max()! + margin, ys.max()! + margin)
        return ArmShape(points: points, suckers: suckers, bounds: bounds)
    }
}
