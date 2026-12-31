import AppKit
import SwiftUI

/// Ventana del panel: cuelga de la barra de menús y desaparece en cuanto se pulsa en otro sitio.
final class PanelController: NSObject, NSWindowDelegate {
    let state: PanelState
    var onVisibilityChange: ((Bool) -> Void)?

    private let monitor: Monitor
    private var panel: NSPanel?
    private var watchers: [Any] = []
    private var isClosing = false
    /// Cuándo se cerró por pulsar fuera (en segundos desde el arranque del Mac).
    private var dismissedAt = -Double.infinity

    /// Para medir sin que un clic en otra ventana cierre el panel.
    var isPinned = false

    var isOpen: Bool { panel != nil && !isClosing }

    init(monitor: Monitor, state: PanelState) {
        self.monitor = monitor
        self.state = state
    }

    /// Abre por la medida pulsada o, si ya estaba abierto, cierra.
    func toggle(_ metric: Metric?, from button: NSStatusBarButton?) {
        if isOpen { return close() }
        // La barra de menús es de otro proceso: pulsar el icono cuenta antes como pulsar fuera, y ese mismo clic no debe reabrirlo.
        let sinceDismissal = ProcessInfo.processInfo.systemUptime - dismissedAt
        dismissedAt = -.infinity
        if sinceDismissal < 0.3 { return }
        if let metric, monitor.reading.isAvailable(metric) { state.selected = metric }
        open(from: button)
    }

    func open(from button: NSStatusBarButton?) {
        guard !isOpen else { return }
        panel?.orderOut(nil)
        isClosing = false
        monitor.isDetailed = true

        let host = NSHostingView(rootView: PanelView(monitor: monitor, state: state))
        host.sizingOptions = [.intrinsicContentSize]
        let size = host.fittingSize
        let panel = KeyPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.title = "Octo"
        panel.contentView = Self.glass(around: host, size: size)
        panel.delegate = self
        self.panel = panel

        let frame = Self.frame(size: size, under: button)
        panel.setFrame(frame.offsetBy(dx: 0, dy: Theme.reduceMotion ? 0 : 10), display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(frame, display: true)
        } completionHandler: {
            // La sombra se calcula con lo que haya dibujado: hay que repetirla cuando el cristal ya tiene sus esquinas.
            panel.invalidateShadow()
        }
        watch()
        onVisibilityChange?(true)
    }

    func close() {
        guard let panel, !isClosing else { return }
        isClosing = true
        watchers.forEach(NSEvent.removeMonitor)
        watchers = []
        monitor.isDetailed = false
        onVisibilityChange?(false)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.13
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            // Se suelta todo: con el panel cerrado no queda nada dibujándose.
            panel.orderOut(nil)
            panel.contentView = nil
            if self?.panel === panel {
                self?.panel = nil
                self?.isClosing = false
            }
        }
    }

    /// Cierra porque se ha pulsado en otro sitio.
    func dismiss() {
        guard isOpen, !isPinned else { return }
        dismissedAt = ProcessInfo.processInfo.systemUptime
        close()
    }

    func windowDidResignKey(_ notification: Notification) { dismiss() }

    private func watch() {
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in self?.dismiss() }) {
            watchers.append(outside)
        }
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            self?.handle(event) == true ? nil : event
        }) { watchers.append(keys) }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === panel else { return false }
        if event.modifierFlags.contains(.command) {
            guard event.charactersIgnoringModifiers == "," else { return false }
            state.openSettings()
            return true
        }
        switch event.keyCode {
        case 53: close()
        case 123: state.move(-1, in: monitor.reading)
        case 124: state.move(1, in: monitor.reading)
        default:
            // Del 1 al 8, un número por brazo.
            guard let digit = event.charactersIgnoringModifiers.flatMap(Int.init), (1...8).contains(digit) else { return false }
            state.select(Metric.allCases[digit - 1])
        }
        return true
    }

    private static func frame(size: CGSize, under button: NSStatusBarButton?) -> CGRect {
        let anchor = button?.window.map { $0.convertToScreen(button!.convert(button!.bounds, to: nil)) }
        let screen = button?.window?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        // Sin un ancla visible (icono escondido tras la cámara) se abre en la esquina de siempre.
        let isUsable = anchor.map { screen.frame.intersects($0) && $0.width > 1 } ?? false
        let center = isUsable ? anchor!.midX : visible.maxX - size.width / 2
        let x = min(max(center - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        return CGRect(x: x.rounded(), y: (visible.maxY - size.height - 6).rounded(), width: size.width, height: size.height)
    }

    private static func glass(around content: NSView, size: CGSize) -> NSView {
        let radius: CGFloat = 24
        content.frame = CGRect(origin: .zero, size: size)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: content.frame)
            glass.cornerRadius = radius
            glass.tintColor = NSColor(name: nil) {
                $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0.07, green: 0.10, blue: 0.12, alpha: 0.62) : NSColor(white: 1, alpha: 0.55)
            }
            glass.contentView = content
            // El cristal no recorta la ventana: sin esto, la sombra dibuja un rectángulo detrás de las esquinas.
            let shape = NSView(frame: content.frame)
            shape.wantsLayer = true
            shape.layer?.cornerRadius = radius
            shape.layer?.cornerCurve = .continuous
            shape.layer?.masksToBounds = true
            shape.addSubview(glass)
            return shape
        }
        let effect = NSVisualEffectView(frame: content.frame)
        effect.material = .popover
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = radius
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        content.autoresizingMask = [.width, .height]
        effect.addSubview(content)
        return effect
    }

    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }
}
