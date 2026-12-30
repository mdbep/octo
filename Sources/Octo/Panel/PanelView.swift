import Observation
import SwiftUI

@Observable
final class PanelState {
    var selected: Metric
    var hovered: Metric?
    var range = ChartRange.minute
    /// Dibuja el pulpo quieto, para las capturas de comprobación.
    @ObservationIgnored var isStill = false
    @ObservationIgnored var openSettings: () -> Void = {}

    init(selected: Metric) { self.selected = selected }

    func move(_ step: Int, in reading: Reading) {
        let available = Metric.allCases.filter(reading.isAvailable)
        guard let index = available.firstIndex(of: selected) else { return }
        select(available[(index + step + available.count) % available.count])
    }

    func select(_ metric: Metric) { withAnimation(.snappy(duration: 0.28)) { selected = metric } }
}

struct PanelView: View {
    static let width = OctopusPose.size.width + 32

    var monitor: Monitor
    @Bindable var state: PanelState
    @Namespace private var space

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 18).padding(.top, 15)
            stage.padding(.horizontal, 16).padding(.top, 2)
            DetailView(monitor: monitor, metric: state.selected, range: $state.range)
                .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
                .id(state.selected)
                .transition(.identity)
        }
        .frame(width: Self.width)
        .fixedSize()
    }

    private var header: some View {
        HStack(alignment: .top) {
            Button { monitor.headline.metric.map(state.select) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(monitor.headline.text).font(.system(size: 17, weight: .semibold)).foregroundStyle(.primary)
                    Text(monitor.headline.detail).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(monitor.headline.metric != nil)
            Spacer(minLength: 8)
            Button(action: state.openSettings) {
                Image(systemName: "gearshape").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: 28, height: 28).contentShape(Circle())
            }
            .buttonStyle(RoundStyle())
            .help("Ajustes")
            .accessibilityLabel("Ajustes")
        }
        .zIndex(1)
    }

    /// El pulpo con sus ocho números. Cada brazo es un botón de arriba abajo.
    private var stage: some View {
        VStack(spacing: 0) {
            if state.isStill {
                OctopusStill(reading: monitor.reading, selected: state.selected)
            } else {
                OctopusStage(reading: monitor.reading, selected: state.selected, hovered: state.hovered)
                    .frame(width: OctopusPose.size.width, height: OctopusPose.size.height)
            }
            HStack(spacing: 0) {
                ForEach(Metric.allCases) { label($0) }
            }
        }
        .overlay {
            HStack(spacing: 0) {
                ForEach(Metric.allCases) { metric in
                    Button { state.select(metric) } label: { Color.clear.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .onHover { inside in
                            if inside { state.hovered = metric } else if state.hovered == metric { state.hovered = nil }
                        }
                        .accessibilityLabel(metric.title)
                        .accessibilityValue(monitor.reading.text(metric, tight: false))
                        .accessibilityAddTraits(state.selected == metric ? .isSelected : [])
                }
            }
            .padding(.top, 76)
        }
    }

    private func label(_ metric: Metric) -> some View {
        let severity = monitor.reading.severity(metric)
        let isSelected = state.selected == metric
        return VStack(spacing: 0) {
            Text(monitor.reading.text(metric))
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(severity == .calm ? Color.primary : Theme.signal(severity))
            Text(metric == .temperature ? "Temp." : metric == .memory ? "RAM" : metric.title)
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .frame(height: 36)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.fillStrong).matchedGeometryEffect(id: "elegido", in: space)
            } else if state.hovered == metric {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.fill)
            }
        }
        .opacity(monitor.reading.isAvailable(metric) ? 1 : 0.4)
        .accessibilityHidden(true)
    }
}

struct RoundStyle: ButtonStyle {
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Circle().fill(configuration.isPressed ? Theme.fillStrong : isHovering ? Theme.fill : .clear))
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovering = $0 }
    }
}
