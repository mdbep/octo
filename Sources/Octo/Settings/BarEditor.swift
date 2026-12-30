import SwiftUI

/// Editor de la barra: se toca directamente sobre una réplica viva de lo que hay arriba.
struct BarEditor: View {
    var monitor: Monitor
    @Bindable var preferences: Preferences
    @State private var selection: UUID?
    @State private var drag: (id: UUID, offset: CGFloat)?

    private var items: [BarItem] { preferences.bar.items }
    private var selected: BarItem? { items.first { $0.id == selection } ?? items.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            strip
            if let selected { styles(for: selected) }
            Divider()
            presets
            Divider()
            palette
        }
        .animation(.snappy(duration: 0.25), value: preferences.bar)
    }

    // MARK: Réplica

    private var strip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                Spacer(minLength: 0)
                ForEach(items) { item in chip(item) }
                addMenu
                Spacer(minLength: 0)
            }
            .frame(height: 58)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.fill))
            HStack {
                Text("Arrastra para ordenar. Pulsa un elemento para cambiarlo.")
                Spacer()
                Text("Ocupa \(Int(BarRenderer.layout(items.map(content)).width)) puntos").monospacedDigit()
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func content(_ item: BarItem) -> BarContent { BarContent.make(item, reading: monitor.reading, history: monitor.history) }

    private func chip(_ item: BarItem) -> some View {
        let isSelected = item.id == selected?.id, isDragging = drag?.id == item.id
        return Image(nsImage: BarRenderer.image([content(item)], palette: preferences.bar.palette))
            .padding(.horizontal, 6).frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isSelected ? Theme.series.opacity(0.18) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(isSelected ? Theme.series : .clear, lineWidth: 1.5))
            .scaleEffect(isDragging ? 1.08 : 1)
            .shadow(color: .black.opacity(isDragging ? 0.2 : 0), radius: 6, y: 3)
            .offset(x: isDragging ? drag!.offset : 0)
            .zIndex(isDragging ? 1 : 0)
            .contentShape(Rectangle())
            .onTapGesture { selection = item.id }
            .gesture(reorder(item))
            .help(item.title)
            .accessibilityElement()
            .accessibilityLabel("\(item.title), \(item.style.title)")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { selection = item.id }
            .accessibilityAction(named: "Mover a la izquierda") { move(item.id, by: -1) }
            .accessibilityAction(named: "Mover a la derecha") { move(item.id, by: 1) }
    }

    private func width(_ item: BarItem) -> CGFloat { BarRenderer.layout([content(item)]).width + 14 }

    private func reorder(_ item: BarItem) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                selection = item.id
                var offset = value.translation.width - (dragShift ?? 0)
                guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
                // Al cruzar la mitad del vecino se intercambian, y el arrastre se corrige con lo que se ha movido el hueco.
                if offset > 0, index + 1 < items.count, offset > width(items[index + 1]) / 2 {
                    let jump = width(items[index + 1])
                    move(item.id, by: 1)
                    dragShift = (dragShift ?? 0) + jump
                    offset -= jump
                } else if offset < 0, index > 0, -offset > width(items[index - 1]) / 2 {
                    let jump = width(items[index - 1])
                    move(item.id, by: -1)
                    dragShift = (dragShift ?? 0) - jump
                    offset += jump
                }
                drag = (item.id, offset)
            }
            .onEnded { _ in
                withAnimation(.snappy(duration: 0.25)) { drag = nil }
                dragShift = nil
            }
    }

    @State private var dragShift: CGFloat?

    private func move(_ id: UUID, by step: Int) {
        guard let index = items.firstIndex(where: { $0.id == id }), items.indices.contains(index + step) else { return }
        preferences.bar.items.swapAt(index, index + step)
    }

    private var addMenu: some View {
        Menu {
            if !items.contains(where: { $0.style == .octopus }) {
                Button("Pulpo") { add(.octopus()) }
                Divider()
            }
            ForEach(Metric.allCases.filter(monitor.reading.isAvailable)) { metric in
                Button { add(BarItem(metric: metric, style: BarStyle.available(for: metric)[0])) } label: { Label(metric.title, systemImage: metric.symbol) }
            }
        } label: {
            Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
        }
        .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden)
        .frame(width: 30, height: 38)
        .help("Añadir a la barra")
        .accessibilityLabel("Añadir a la barra")
    }

    private func add(_ item: BarItem) {
        preferences.bar.items.append(item)
        selection = item.id
    }

    // MARK: Estilo del elemento

    private func styles(for item: BarItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(item.title).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Quitar de la barra") { remove(item) }.disabled(items.count == 1).controlSize(.small)
            }
            if let metric = item.metric {
                HStack(spacing: 8) {
                    ForEach(BarStyle.available(for: metric)) { style in
                        styleButton(BarItem(id: item.id, metric: metric, style: style), isSelected: style == item.style)
                    }
                }
            } else {
                Text("Cada pata es una medida, en el orden del panel: CPU, GPU, memoria, temperatura, energía, red, disco y batería.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 58, alignment: .topLeading)
            }
        }
    }

    private func styleButton(_ option: BarItem, isSelected: Bool) -> some View {
        Button { update(option) } label: {
            VStack(spacing: 5) {
                Image(nsImage: BarRenderer.image([content(option)], palette: preferences.bar.palette)).frame(height: 24)
                Text(option.style.title).font(.system(size: 11)).foregroundStyle(isSelected ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity).frame(height: 58)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isSelected ? Theme.series.opacity(0.18) : Theme.fill))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(isSelected ? Theme.series : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.style.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func update(_ item: BarItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        preferences.bar.items[index] = item
    }

    private func remove(_ item: BarItem) {
        guard items.count > 1, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        preferences.bar.items.remove(at: index)
        selection = items[min(index, items.count - 1)].id
    }

    // MARK: Combinaciones y color

    private var presets: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Empezar desde una combinación").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 8) {
                ForEach(BarConfig.presets, id: \.name) { preset in
                    Button(preset.name) {
                        preferences.bar.items = preset.items().filter { $0.metric.map(monitor.reading.isAvailable) ?? true }
                        selection = nil
                    }
                }
            }
        }
    }

    private var palette: some View {
        Picker(selection: $preferences.bar.palette) {
            ForEach(BarPalette.allCases) { Text($0.title).tag($0) }
        } label: {
            Text("Color").font(.system(size: 13, weight: .semibold))
        }
        .pickerStyle(.radioGroup)
    }
}
