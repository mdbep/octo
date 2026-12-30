import AppKit

/// El hueco de Octo en la barra de menús. Un clic abre el panel por la medida que se ha pulsado.
final class StatusItemController: NSObject {
    var onOpen: ((Metric?) -> Void)?
    var menu: (() -> NSMenu)?

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let monitor: Monitor
    private var contents: [BarContent] = []
    private var palette: BarPalette?

    var config: BarConfig {
        didSet {
            guard config != oldValue else { return }
            monitor.barMetrics = config.metrics
            refresh()
        }
    }

    init(monitor: Monitor, config: BarConfig) {
        self.monitor = monitor
        self.config = config
        super.init()
        item.autosaveName = "Octo"
        monitor.barMetrics = config.metrics
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(clicked)
        // Como los menús del sistema: responde al pulsar, no al soltar.
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        button.imagePosition = .imageOnly
        refresh()
    }

    var button: NSStatusBarButton? { item.button }

    func refresh() {
        let next = config.items.map { BarContent.make($0, reading: monitor.reading, history: monitor.history) }
        guard next != contents || palette != config.palette else { return }
        contents = next
        palette = config.palette
        item.button?.image = BarRenderer.image(next, palette: config.palette)
        item.button?.setAccessibilityLabel("Octo")
        item.button?.setAccessibilityValue(Metric.allCases.filter(monitor.reading.isAvailable)
            .map { "\($0.title) \(monitor.reading.text($0, tight: false))" }.joined(separator: ", "))
    }

    func setHighlighted(_ highlighted: Bool) {
        // Después del clic macOS apaga el botón por su cuenta; hay que esperar a que lo haga.
        DispatchQueue.main.async { self.item.button?.highlight(highlighted) }
    }

    @objc private func clicked() {
        guard let event = NSApp.currentEvent, let button = item.button else { return onOpen?(nil) ?? () }
        if event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
            guard let menu = menu?() else { return }
            menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.maxY + 6), in: button)
            return
        }
        let layout = BarRenderer.layout(contents)
        let x = button.convert(event.locationInWindow, from: nil).x - (button.bounds.width - layout.width) / 2
        onOpen?(layout.index(at: x).flatMap { config.items.indices.contains($0) ? config.items[$0].metric : nil })
    }
}
