import SwiftUI

enum ChartRange: Double, CaseIterable, Identifiable {
    case minute = 60, tenMinutes = 600, hour = 3600
    var id: Double { rawValue }
    var title: String {
        switch self {
        case .minute: "1 min"
        case .tenMinutes: "10 min"
        case .hour: "1 h"
        }
    }

    func ago(_ x: Double) -> String {
        let seconds = Int(((1 - x) * rawValue).rounded())
        return seconds < 2 ? "ahora" : seconds < 90 ? "hace \(seconds) s" : "hace \(seconds / 60) min"
    }
}

/// Curva del historial. Una serie llena hacia arriba; con dos, la segunda se dibuja hacia abajo.
struct HistoryChart: View {
    struct Line {
        var name: String
        var points: [Series.Point]
        var color: Color
    }

    var top: Line
    var bottom: Line?
    var range: ChartRange
    /// Tope del eje. Lo comparten las dos mitades: siempre hay una sola escala.
    var ceiling: Double
    var floor = 0.0
    var format: (Double) -> String
    @State private var hover: CGFloat?

    /// Sitio para el número del tope, que así nunca pisa la curva, y para el punto que marca el ahora.
    private static let headroom: CGFloat = 13
    private static let inset: CGFloat = 4

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let axis = bottom == nil ? size.height - 0.5 : size.height / 2
            Plot(top: curve(top, size, axis, axis - Self.headroom, true),
                 bottom: bottom.map { curve($0, size, axis, size.height - axis - Self.headroom, false) },
                 axis: axis, showsNow: hover == nil)
            .overlay(alignment: .topLeading) { limit }
            .overlay(alignment: .topLeading) { readout(size, axis) }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { hover = point.x / (size.width - Self.inset) } else { hover = nil }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Historial de \(top.name)")
        .accessibilityValue(top.points.last.map { format($0.value) } ?? "sin datos")
    }

    private var limit: some View {
        Text(format(ceiling)).font(.system(size: 9).monospacedDigit()).foregroundStyle(.tertiary)
            .opacity(hover == nil ? 1 : 0)
    }

    private func position(_ point: Series.Point, _ size: CGSize, _ axis: CGFloat, _ height: CGFloat, _ up: Bool) -> CGPoint {
        let level = Scale.clamp((point.value - floor) / max(0.0001, ceiling - floor))
        return CGPoint(x: point.x * (size.width - Self.inset), y: axis + (up ? -1 : 1) * level * height)
    }

    private func curve(_ line: Line, _ size: CGSize, _ axis: CGFloat, _ height: CGFloat, _ up: Bool) -> Plot.Curve {
        Plot.Curve(points: line.points.map { position($0, size, axis, height, up) }, color: NSColor(line.color), edge: up ? axis - height : axis + height)
    }

    /// Pendientes de Fritsch y Carlson: la curva pasa por todos los datos sin inventarse picos entre ellos.
    static func monotoneSlopes(_ points: [CGPoint]) -> [CGFloat] {
        guard points.count > 1 else { return points.map { _ in 0 } }
        let secants = zip(points, points.dropFirst()).map { $1.x > $0.x ? ($1.y - $0.y) / ($1.x - $0.x) : 0 }
        return points.indices.map { index in
            guard index > 0, index < secants.count else { return index == 0 ? secants[0] : secants[index - 1] }
            let before = secants[index - 1], after = secants[index]
            return before * after <= 0 ? 0 : 2 * before * after / (before + after)
        }
    }

    @ViewBuilder
    private func readout(_ size: CGSize, _ axis: CGFloat) -> some View {
        if let hover, let point = nearest(top.points, hover) {
            let x = point.x * (size.width - Self.inset)
            Rectangle().fill(.primary.opacity(0.35)).frame(width: 1, height: size.height).offset(x: x - 0.5)
            marker(position(point, size, axis, axis - Self.headroom, true), top.color)
            if let bottom, let other = nearest(bottom.points, hover) {
                marker(position(other, size, axis, size.height - axis - Self.headroom, false), bottom.color)
            }
            VStack(alignment: .leading, spacing: 1) {
                row(top, point.value)
                if let bottom, let other = nearest(bottom.points, hover) { row(bottom, other.value) }
                Text(range.ago(point.x)).font(.system(size: 9.5)).foregroundStyle(.secondary)
            }
            .fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.hairline))
            .offset(x: x > size.width * 0.62 ? x - (bottom == nil ? 74 : 104) : x + 8, y: 0)
            .allowsHitTesting(false)
        }
    }

    private func row(_ line: Line, _ value: Double) -> some View {
        HStack(spacing: 4) {
            if bottom != nil { Capsule().fill(line.color).frame(width: 8, height: 2.5) }
            Text(format(value)).font(.system(size: 11, weight: .semibold).monospacedDigit())
        }
    }

    private func marker(_ point: CGPoint, _ color: Color) -> some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
            .offset(x: point.x - 3.5, y: point.y - 3.5)
    }

    private func nearest(_ points: [Series.Point], _ x: CGFloat) -> Series.Point? { points.min { abs($0.x - x) < abs($1.x - x) } }

    /// Un tope redondo por encima del máximo, para que la escala no cambie a cada segundo.
    static func niceCeiling(_ maximum: Double, minimum: Double) -> Double {
        let value = max(maximum * 1.1, minimum)
        let magnitude = pow(10, Foundation.floor(log10(value)))
        for step in [1.0, 2, 3, 5, 10] where value <= step * magnitude * 1.0001 { return step * magnitude }
        return 10 * magnitude
    }
}

/// El trazo, con Core Graphics. `Canvas` monta otro motor de GPU aparte, que gasta más que la propia línea.
private struct Plot: NSViewRepresentable {
    struct Curve: Equatable {
        var points: [CGPoint]
        var color: NSColor
        /// Altura del tope, donde el relleno es más intenso.
        var edge: CGFloat
    }

    var top: Curve
    var bottom: Curve?
    var axis: CGFloat
    var showsNow: Bool

    func makeNSView(context: Context) -> PlotView { PlotView() }

    func updateNSView(_ view: PlotView, context: Context) {
        let curves = [top] + (bottom.map { [$0] } ?? [])
        guard view.curves != curves || view.axis != axis || view.showsNow != showsNow else { return }
        view.curves = curves
        view.axis = axis
        view.showsNow = showsNow
        view.needsDisplay = true
    }

    final class PlotView: NSView {
        var curves: [Curve] = []
        var axis: CGFloat = 0
        var showsNow = true

        override init(frame: NSRect) {
            super.init(frame: frame)
            // La curva empieza un poco antes del borde para que entre cortada, no de golpe.
            clipsToBounds = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) no está soportado") }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.setFillColor(NSColor.labelColor.withAlphaComponent(0.14).cgColor)
            context.fill(CGRect(x: 0, y: axis - 0.5, width: bounds.width, height: 1))
            for curve in curves { draw(curve, in: context) }
        }

        private func draw(_ curve: Curve, in context: CGContext) {
            guard let first = curve.points.first, let last = curve.points.last else { return }
            let line = CGMutablePath()
            line.move(to: first)
            let slopes = HistoryChart.monotoneSlopes(curve.points)
            for index in curve.points.indices.dropLast() {
                let from = curve.points[index], to = curve.points[index + 1], third = (to.x - from.x) / 3
                line.addCurve(to: to, control1: CGPoint(x: from.x + third, y: from.y + slopes[index] * third),
                              control2: CGPoint(x: to.x - third, y: to.y - slopes[index + 1] * third))
            }
            let area = line.mutableCopy()!
            area.addLine(to: CGPoint(x: last.x, y: axis))
            area.addLine(to: CGPoint(x: first.x, y: axis))
            area.closeSubpath()
            let colors = [curve.color.withAlphaComponent(0.34).cgColor, curve.color.withAlphaComponent(0.05).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: nil) {
                context.saveGState()
                context.addPath(area)
                context.clip()
                context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: curve.edge), end: CGPoint(x: 0, y: axis), options: [])
                context.restoreGState()
            }
            context.addPath(line)
            context.setStrokeColor(curve.color.cgColor)
            context.setLineWidth(1.75)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
            if showsNow {
                context.setFillColor(curve.color.cgColor)
                context.fillEllipse(in: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6))
            }
        }
    }
}
