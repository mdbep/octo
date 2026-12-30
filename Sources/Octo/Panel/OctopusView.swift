import AppKit
import SwiftUI

/// El pulpo vivo. Solo consume mientras el panel está abierto y nadie lo tapa.
final class OctopusView: NSView {
    private let metalLayer = CAMetalLayer()
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private(set) var pose = OctopusPose()
    private var hasReading = false
    private var needsStill = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        metalLayer.device = OctopusRenderer.shared?.device
        metalLayer.pixelFormat = OctopusRenderer.pixelFormat
        metalLayer.isOpaque = false
        metalLayer.framebufferOnly = false
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer?.addSublayer(metalLayer)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no está soportado") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(reading: Reading, selected: Metric?, hovered: Metric?) {
        pose.update(reading: reading, selected: selected, hovered: hovered)
        if !hasReading {
            // Al abrir, los brazos parten de cero y se llenan: se ve de un vistazo dónde está la carga.
            hasReading = true
            pose.heat.settle()
            pose.lid.settle()
            if Theme.reduceMotion { pose.settle() }
        }
        needsStill = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scale = window?.backingScaleFactor ?? 2
        metalLayer.frame = bounds
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        CATransaction.commit()
        needsStill = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFrameRateRange = ProcessInfo.processInfo.isLowPowerModeEnabled
            ? CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30) : CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func frame(_ link: CADisplayLink) {
        guard let window, window.occlusionState.contains(.visible) else { return }
        let elapsed = lastFrame == 0 ? 1.0 / 60 : link.timestamp - lastFrame
        lastFrame = link.timestamp
        if Theme.reduceMotion {
            // Con «Reducir movimiento» solo se redibuja cuando hay datos nuevos.
            guard needsStill else { return }
            pose.settle()
        } else {
            follow(window.mouseLocationOutsideOfEventStream)
            pose.advance(elapsed)
        }
        needsStill = false
        draw()
    }

    /// Los ojos siguen al ratón por toda la pantalla.
    private func follow(_ mouse: NSPoint) {
        let point = convert(mouse, from: nil)
        let dx = (point.x - bounds.midX) / 160, dy = (bounds.maxY - 88 - point.y) / 160
        let length = max(1, (dx * dx + dy * dy).squareRoot())
        pose.lookX.target = dx / length
        pose.lookY.target = dy / length
    }

    private func draw() {
        guard metalLayer.drawableSize.width > 0, let renderer = OctopusRenderer.shared, let drawable = metalLayer.nextDrawable() else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        renderer.draw(pose, dark: isDark, scale: metalLayer.contentsScale, to: drawable)
    }
}

struct OctopusStage: NSViewRepresentable {
    var reading: Reading
    var selected: Metric?
    var hovered: Metric?

    func makeNSView(context: Context) -> OctopusView { OctopusView(frame: CGRect(origin: .zero, size: OctopusPose.size)) }
    func updateNSView(_ view: OctopusView, context: Context) { view.update(reading: reading, selected: selected, hovered: hovered) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: OctopusView, context: Context) -> CGSize? { OctopusPose.size }
}

/// El mismo pulpo como imagen fija, para las comprobaciones visuales y los ajustes.
struct OctopusStill: View {
    @Environment(\.colorScheme) private var scheme
    var reading: Reading
    var selected: Metric?

    var body: some View {
        if let image = render() {
            Image(decorative: image, scale: 2).resizable().frame(width: OctopusPose.size.width, height: OctopusPose.size.height)
        }
    }

    private func render() -> CGImage? {
        var pose = OctopusPose()
        pose.update(reading: reading, selected: selected, hovered: nil)
        pose.settle()
        pose.phase = 1.2
        pose.time = 1
        return OctopusRenderer.shared?.image(pose, dark: scheme == .dark, scale: 2)
    }
}
