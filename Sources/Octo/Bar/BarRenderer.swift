import AppKit

/// Lo que se ve de un elemento, ya redondeado a lo que cabe en un píxel.
/// Si no cambia entre dos lecturas, la barra de menús no se vuelve a dibujar.
struct BarContent: Equatable {
    var item: BarItem
    var text = ""
    var second = ""
    var levels: [UInt8] = []
    var severities: [Severity] = []

    var severity: Severity { severities.max() ?? .calm }

    static func make(_ item: BarItem, reading: Reading, history: History) -> BarContent {
        var content = BarContent(item: item)
        guard let metric = item.metric, item.style != .octopus else {
            content.levels = Metric.allCases.map { quantize(reading.level($0), 16) }
            content.severities = Metric.allCases.map(reading.severity)
            return content
        }
        content.severities = [reading.severity(metric)]
        switch item.style {
        case .octopus: break
        case .value, .number: content.text = reading.text(metric)
        case .bar, .ring: content.levels = [quantize(reading.level(metric), 28)]
        case .cores: content.levels = CPUTopology.current.clusters.flatMap { $0.cores }.map {
            $0 < reading.cpu.cores.count ? quantize(reading.cpu.cores[$0], 8) : 0
        }
        case .graph: content.levels = history[metric].tail(BarRenderer.graphSamples).map { quantize(level(metric, $0), 26) }
        case .flow:
            let flow = metric == .disk ? reading.disk : reading.network
            content.text = Format.tightRate(flow.output)
            content.second = Format.tightRate(flow.input)
        }
        return content
    }

    private static func quantize(_ level: Double, _ steps: Double) -> UInt8 { UInt8((Scale.clamp(level) * steps).rounded()) }

    private static func level(_ metric: Metric, _ value: Double) -> Double {
        switch metric {
        case .temperature: Scale.temperature(value)
        case .power: Scale.power(value)
        case .network, .disk: Scale.throughput(value)
        default: value
        }
    }
}

/// Dibuja la barra de menús. Las medidas están pensadas para caer en píxeles enteros a 2×.
enum BarRenderer {
    static let height: CGFloat = 22
    static let spacing: CGFloat = 9
    static let graphSamples = 15

    struct Layout {
        var frames: [CGRect]
        var width: CGFloat

        /// El elemento que hay bajo una posición horizontal, contando la mitad de cada hueco.
        func index(at x: CGFloat) -> Int? {
            frames.indices.min { abs(frames[$0].midX - x) - frames[$0].width / 2 < abs(frames[$1].midX - x) - frames[$1].width / 2 }
        }
    }

    static func layout(_ contents: [BarContent]) -> Layout {
        var x: CGFloat = 0
        let frames = contents.map { content -> CGRect in
            let frame = CGRect(x: x, y: 0, width: width(content), height: height)
            x = frame.maxX + spacing
            return frame
        }
        return Layout(frames: frames, width: max(1, x - spacing))
    }

    static func image(_ contents: [BarContent], palette: BarPalette) -> NSImage {
        let layout = layout(contents)
        let isTemplate = palette == .mono || (palette == .alerts && contents.allSatisfy { $0.severity == .calm })
        // El bloque se ejecuta al pintar, con la apariencia de la barra en ese momento.
        let image = NSImage(size: CGSize(width: layout.width, height: height), flipped: true) { _ in
            let ink = isTemplate ? NSColor.black : NSColor.labelColor
            for (content, frame) in zip(contents, layout.frames) {
                draw(content, in: frame, ink: ink, palette: isTemplate ? .mono : palette)
            }
            return true
        }
        image.isTemplate = isTemplate
        return image
    }

    // MARK: Medidas

    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    private static let labelFont = NSFont.systemFont(ofSize: 7, weight: .bold)
    private static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
    private static let flowFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)

    /// Hueco fijo para el valor más ancho habitual: así la barra no baila cuando pasa de 9 a 10 %.
    private static func widest(_ metric: Metric) -> String {
        switch metric {
        case .temperature: "88°"
        case .power: "88W"
        case .network, .disk: "888K"
        default: "88%"
        }
    }

    private static func measure(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private static func width(_ content: BarContent) -> CGFloat {
        guard let metric = content.item.metric else { return 23 }
        switch content.item.style {
        case .octopus: return 23
        case .value: return max(measure(widest(metric), valueFont), measure(content.text, valueFont), measure(metric.short, labelFont) + 1)
        case .number: return 17 + max(measure(widest(metric), numberFont), measure(content.text, numberFont))
        case .graph: return CGFloat(graphSamples * 2)
        case .bar: return 5
        case .ring: return 16
        case .cores: return CGFloat(coreColumns(content.levels.count)) * 5.5 - 1.5
        case .flow: return 8 + max(measure("888K", flowFont), measure(content.text, flowFont), measure(content.second, flowFont))
        }
    }

    private static func coreColumns(_ count: Int) -> Int { count <= 8 ? (count + 1) / 2 : (count + 2) / 3 }

    // MARK: Dibujo

    private static func color(_ severity: Severity, ink: NSColor, palette: BarPalette) -> NSColor {
        switch palette {
        case .mono: return ink
        case .alerts: return severity == .calm ? ink : accent(severity)
        case .color: return accent(severity)
        }
    }

    private static func accent(_ severity: Severity) -> NSColor {
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark])
            .map { $0 == .darkAqua || $0 == .vibrantDark } ?? false
        let base = Theme.tint(severity)
        // Más oscuro sobre barras claras y más claro sobre barras oscuras, para que se lea en las dos.
        return (isDark ? base.mixed(with: Theme.ivory, 0.22) : base.mixed(with: Theme.ink, 0.3)).nsColor
    }

    private static func text(_ string: String, _ font: NSFont, _ color: NSColor, right: CGFloat, baseline: CGFloat, kern: CGFloat = 0) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: kern]
        let size = (string as NSString).size(withAttributes: attributes)
        (string as NSString).draw(at: CGPoint(x: right - size.width, y: baseline - font.ascender), withAttributes: attributes)
    }

    private static func draw(_ content: BarContent, in frame: CGRect, ink: NSColor, palette: BarPalette) {
        let track = ink.withAlphaComponent(0.26)
        let fill = color(content.severity, ink: ink, palette: palette)
        switch content.item.style {
        case .octopus:
            drawOctopus(content, in: frame, ink: ink, palette: palette)

        case .value:
            let short = content.item.metric?.short ?? ""
            let center = frame.midX
            let labelWidth = (short as NSString).size(withAttributes: [.font: labelFont, .kern: 0.3]).width
            text(short, labelFont, ink.withAlphaComponent(0.72), right: center + labelWidth / 2, baseline: 8, kern: 0.3)
            let valueWidth = (content.text as NSString).size(withAttributes: [.font: valueFont]).width
            text(content.text, valueFont, palette == .color ? (content.severity == .calm ? ink : fill) : fill, right: center + valueWidth / 2, baseline: 18.5)

        case .number:
            drawSymbol(content.item.metric?.symbol ?? "circle", in: CGRect(x: frame.minX, y: 4, width: 14, height: 14), color: fill)
            text(content.text, numberFont, palette == .color && content.severity == .calm ? ink : fill, right: frame.maxX, baseline: 15.5)

        case .graph:
            let area = CGRect(x: frame.minX, y: 4, width: frame.width, height: 14)
            let missing = graphSamples - content.levels.count
            for index in 0..<graphSamples {
                let level = index < missing ? 0 : CGFloat(content.levels[index - missing]) / 26
                let height = max(1, (level * area.height * 2).rounded() / 2)
                (index < missing ? track : fill).setFill()
                NSBezierPath(roundedRect: CGRect(x: area.minX + CGFloat(index) * 2, y: area.maxY - height, width: 1.5, height: height),
                             xRadius: 0.75, yRadius: 0.75).fill()
            }

        case .bar:
            let area = CGRect(x: frame.minX, y: 4, width: 5, height: 14)
            track.setFill()
            NSBezierPath(roundedRect: area, xRadius: 2.5, yRadius: 2.5).fill()
            let height = max(2, CGFloat(content.levels.first ?? 0) / 28 * area.height)
            fill.setFill()
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: area, xRadius: 2.5, yRadius: 2.5).addClip()
            CGRect(x: area.minX, y: area.maxY - height, width: area.width, height: height).fill()
            NSGraphicsContext.restoreGraphicsState()

        case .ring:
            let center = CGPoint(x: frame.midX, y: height / 2), radius: CGFloat = 6.5
            let circle = NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            circle.lineWidth = 2.5
            track.setStroke()
            circle.stroke()
            let level = CGFloat(content.levels.first ?? 0) / 28
            guard level > 0 else { return }
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius, startAngle: -90, endAngle: -90 + 360 * min(level, 0.999), clockwise: false)
            arc.lineWidth = 2.5
            arc.lineCapStyle = .round
            fill.setStroke()
            arc.stroke()

        case .cores:
            // Cada núcleo es una ventosa que se llena.
            let columns = coreColumns(content.levels.count)
            let rows = (content.levels.count + columns - 1) / columns
            let top = (height - CGFloat(rows) * 5.5 + 1.5) / 2
            for (index, level) in content.levels.enumerated() {
                let cell = CGRect(x: frame.minX + CGFloat(index % columns) * 5.5, y: top + CGFloat(index / columns) * 5.5, width: 4, height: 4)
                track.setFill()
                NSBezierPath(ovalIn: cell).fill()
                guard level > 0 else { continue }
                let inset = 2 - 2 * (CGFloat(level) / 8).squareRoot()
                fill.setFill()
                NSBezierPath(ovalIn: cell.insetBy(dx: inset, dy: inset)).fill()
            }

        case .flow:
            for (string, up, baseline) in [(content.text, true, 9.5), (content.second, false, 19)] as [(String, Bool, CGFloat)] {
                let isQuiet = string == "0K"
                let tone = isQuiet ? ink.withAlphaComponent(0.45) : palette == .color ? ink : fill
                text(string, flowFont, tone, right: frame.maxX, baseline: baseline)
                drawArrow(up: up, at: CGPoint(x: frame.minX + 2.5, y: baseline - 3.25), color: isQuiet ? tone : palette == .color ? fill : tone)
            }
        }
    }

    private static func drawArrow(up: Bool, at center: CGPoint, color: NSColor) {
        let path = NSBezierPath(), half: CGFloat = 2.5, direction: CGFloat = up ? -1 : 1
        path.move(to: CGPoint(x: center.x - half, y: center.y - direction * 1.75))
        path.line(to: CGPoint(x: center.x + half, y: center.y - direction * 1.75))
        path.line(to: CGPoint(x: center.x, y: center.y + direction * 2))
        path.close()
        color.setFill()
        path.fill()
    }

    private static func drawSymbol(_ name: String, in rect: CGRect, color: NSColor) {
        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium).applying(.init(paletteColors: [color]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
        let size = symbol.size, scale = min(1, rect.width / size.width, rect.height / size.height)
        let target = CGRect(x: rect.midX - size.width * scale / 2, y: rect.midY - size.height * scale / 2, width: size.width * scale, height: size.height * scale)
        symbol.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// El pulpo en miniatura: cada pata es una medida y crece con su nivel.
    private static func drawOctopus(_ content: BarContent, in frame: CGRect, ink: NSColor, palette: BarPalette) {
        let x = frame.minX
        let head = NSBezierPath()
        head.windingRule = .evenOdd
        // Manto redondo que se abre en una falda de la que cuelgan las patas.
        head.move(to: CGPoint(x: x, y: 14.5))
        head.curve(to: CGPoint(x: x + 5, y: 8), controlPoint1: CGPoint(x: x + 0.4, y: 12), controlPoint2: CGPoint(x: x + 5, y: 12))
        head.curve(to: CGPoint(x: x + 11.5, y: 1), controlPoint1: CGPoint(x: x + 5, y: 3.8), controlPoint2: CGPoint(x: x + 7.6, y: 1))
        head.curve(to: CGPoint(x: x + 18, y: 8), controlPoint1: CGPoint(x: x + 15.4, y: 1), controlPoint2: CGPoint(x: x + 18, y: 3.8))
        head.curve(to: CGPoint(x: x + 23, y: 14.5), controlPoint1: CGPoint(x: x + 18, y: 12), controlPoint2: CGPoint(x: x + 22.6, y: 12))
        head.close()
        for eye in [8.6, 14.4] as [CGFloat] {
            head.appendOval(in: CGRect(x: x + eye - 1.5, y: 7.25, width: 3, height: 2.5))
        }
        (palette == .color ? color(content.severity, ink: ink, palette: palette) : ink).setFill()
        head.fill()

        for index in 0..<8 where index < content.levels.count {
            let left = x + CGFloat(index) * 3
            let severity = content.severities[index]
            let leg = CGRect(x: left, y: 14.25, width: 2, height: 7.5)
            ink.withAlphaComponent(0.26).setFill()
            rounded(leg).fill()
            let length = 1.5 + CGFloat(content.levels[index]) / 16 * 6
            color(severity, ink: ink, palette: palette).setFill()
            rounded(CGRect(x: left, y: 14.25, width: 2, height: length)).fill()
        }
    }

    /// Pata: recta por arriba, donde nace, y redonda en la punta.
    private static func rounded(_ rect: CGRect) -> NSBezierPath {
        let path = NSBezierPath(), r = rect.width / 2
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.line(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.line(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.appendArc(withCenter: CGPoint(x: rect.midX, y: rect.maxY - r), radius: r, startAngle: 0, endAngle: 180, clockwise: false)
        path.close()
        return path
    }
}
