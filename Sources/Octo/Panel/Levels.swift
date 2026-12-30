import AppKit
import SwiftUI

// Lo que se mueve cada segundo se dibuja con capas de Core Animation: la animación la hace el sistema
// y Octo no gasta nada entre una lectura y la siguiente.

/// Barra fina con pista, para ventiladores, discos y listas.
struct Meter: NSViewRepresentable {
    var level: Double
    var color: Color = Theme.series
    var height: CGFloat = 4

    func makeNSView(context: Context) -> MeterView { MeterView() }
    func updateNSView(_ view: MeterView, context: Context) { view.update(level: Scale.clamp(level), color: NSColor(color)) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MeterView, context: Context) -> CGSize? {
        CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: height)
    }
}

final class MeterView: NSView {
    private let bar = CALayer()
    private var level = 0.0
    private var color = NSColor.clear

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(bar)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no está soportado") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor(Theme.fillStrong).cgColor
        bar.backgroundColor = color.cgColor
    }

    func update(level: Double, color: NSColor) {
        if color != self.color {
            self.color = color
            needsDisplay = true
        }
        guard level != self.level else { return }
        self.level = level
        place(animated: bounds.width > 0)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        place(animated: false)
    }

    private func place(animated: Bool) {
        CATransaction.animate(animated) {
            bar.cornerRadius = bounds.height / 2
            bar.frame = CGRect(x: 0, y: 0, width: max(bounds.height, bounds.width * level), height: bounds.height)
        }
    }
}

/// Una barra repartida en trozos, como la memoria entre apps, sistema y caché.
struct SplitBar: NSViewRepresentable {
    struct Part: Equatable {
        var name: String
        var level: Double
        var opacity: Double
    }

    var parts: [Part]
    var color: Color = Theme.series

    func makeNSView(context: Context) -> SplitBarView { SplitBarView() }
    func updateNSView(_ view: SplitBarView, context: Context) { view.update(parts, NSColor(color)) }
}

final class SplitBarView: NSView {
    private var parts: [SplitBar.Part] = []
    private var color = NSColor.clear
    private var bars: [CALayer] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no está soportado") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor(Theme.fill).cgColor
        for (bar, part) in zip(bars, parts) { bar.backgroundColor = color.withAlphaComponent(part.opacity).cgColor }
    }

    func update(_ parts: [SplitBar.Part], _ color: NSColor) {
        guard parts != self.parts || color != self.color else { return }
        self.parts = parts
        self.color = color
        while bars.count < parts.count {
            let bar = CALayer()
            layer?.addSublayer(bar)
            bars.append(bar)
        }
        needsDisplay = true
        place(animated: bounds.width > 0)
    }

    override func layout() {
        super.layout()
        place(animated: false)
    }

    private func place(animated: Bool) {
        CATransaction.animate(animated) {
            var x: CGFloat = 0
            for (bar, part) in zip(bars, parts) {
                let width = max(2, (bounds.width - 2 * CGFloat(parts.count)) * part.level)
                bar.frame = CGRect(x: x, y: 0, width: width, height: bounds.height)
                x += width + 2
            }
        }
    }
}

/// Los núcleos de un grupo, dibujados como ventosas: cada disco crece con su carga.
struct SuckerRow: NSViewRepresentable {
    var levels: [Double]
    /// Número del primer núcleo, para el texto de ayuda.
    var first: Int
    var size: CGFloat
    var spacing: CGFloat

    func makeNSView(context: Context) -> SuckerRowView { SuckerRowView() }
    func updateNSView(_ view: SuckerRowView, context: Context) { view.update(self) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SuckerRowView, context: Context) -> CGSize? {
        CGSize(width: CGFloat(levels.count) * (size + spacing) - spacing, height: size)
    }
}

final class SuckerRowView: NSView, NSViewToolTipOwner {
    private var rings: [CALayer] = [], discs: [CALayer] = []
    private var row = SuckerRow(levels: [], first: 0, size: 0, spacing: 0)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no está soportado") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        rings.forEach { $0.backgroundColor = NSColor(Theme.fillStrong).cgColor }
        discs.forEach { $0.backgroundColor = NSColor(Theme.series).cgColor }
    }

    func update(_ new: SuckerRow) {
        let isNew = new.levels.count != rings.count || new.size != row.size
        row = new
        if isNew { rebuild() }
        CATransaction.animate(!isNew) {
            for (disc, level) in zip(discs, row.levels) {
                // El área, no el diámetro, es proporcional a la carga.
                let scale = max(0.12, Scale.clamp(level).squareRoot())
                disc.transform = CATransform3DMakeScale(scale, scale, 1)
            }
        }
    }

    private func rebuild() {
        (rings + discs).forEach { $0.removeFromSuperlayer() }
        removeAllToolTips()
        func circle(_ index: Int) -> CALayer {
            let circle = CALayer()
            circle.frame = CGRect(x: CGFloat(index) * (row.size + row.spacing), y: 0, width: row.size, height: row.size)
            circle.cornerRadius = row.size / 2
            layer?.addSublayer(circle)
            return circle
        }
        rings = row.levels.indices.map(circle)
        discs = row.levels.indices.map(circle)
        rings.forEach { addToolTip($0.frame, owner: self, userData: nil) }
        needsDisplay = true
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        let index = min(max(0, Int(point.x / (row.size + row.spacing))), row.levels.count - 1)
        return index < 0 ? "" : "Núcleo \(row.first + index + 1): \(Format.percent(row.levels[index]))"
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityLabel() -> String? {
        "Núcleos del \(row.first + 1) al \(row.first + row.levels.count): " + row.levels.map { Format.percent($0) }.joined(separator: ", ")
    }
}

extension CATransaction {
    static func animate(_ animated: Bool, _ changes: () -> Void) {
        begin()
        if animated, !Theme.reduceMotion {
            setAnimationDuration(0.45)
            setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1))
        } else {
            setDisableActions(true)
        }
        changes()
        commit()
    }
}
