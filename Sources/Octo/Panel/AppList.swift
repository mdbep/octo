import AppKit
import SwiftUI

/// Las apps que más gastan de algo, con un botón para cerrarlas.
struct AppList: View {
    var title: String
    var unit: String
    var apps: [AppUsage]
    var limit = 4
    var emptyText = "Nadie está usando casi nada"
    var amount: (AppUsage) -> Double
    var text: (AppUsage) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(unit)
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.bottom, 2)
            let shown = Array(apps.prefix(limit))
            let highest = shown.map(amount).max() ?? 1
            ForEach(shown) { app in
                AppRow(app: app, level: highest > 0 ? amount(app) / highest : 0, text: text(app))
            }
            if shown.isEmpty {
                Text(emptyText).font(.system(size: 12)).foregroundStyle(.secondary).frame(height: 24)
            }
        }
    }
}

private struct AppRow: View {
    var app: AppUsage
    var level: Double
    var text: String
    @State private var isHovering = false
    @State private var isConfirming = false

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: AppIcons.icon(for: app.path)).resizable().frame(width: 18, height: 18)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(app.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).layoutPriority(1)
                let detail = [app.folder, app.detail].compactMap { $0 }.joined(separator: ", ")
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if isHovering, let running = AppIcons.closable(app) {
                Button(isConfirming ? "¿Seguro?" : "Salir") {
                    if isConfirming { running.terminate() }
                    isConfirming.toggle()
                }
                .buttonStyle(ChipStyle(isProminent: isConfirming))
                .help("Pide a \(app.name) que se cierre, como con ⌘Q")
            } else {
                Meter(level: level, height: 3).frame(width: 44)
            }
            Text(text).font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .frame(minWidth: 44, alignment: .trailing)
        }
        .frame(height: 24)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isHovering ? Theme.fill : .clear))
        .padding(.horizontal, -6)
        .contentShape(Rectangle())
        .onHover { inside in
            isHovering = inside
            if !inside { isConfirming = false }
        }
        .accessibilityElement(children: .combine)
    }
}

struct ChipStyle: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(isProminent ? Color.white : .primary)
            .padding(.horizontal, 8).frame(height: 18)
            .background(Capsule().fill(isProminent ? Theme.coral.color : Theme.fillStrong))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}

enum AppIcons {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(for path: String?) -> NSImage {
        let key = (path ?? "") as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let source = path.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSWorkspace.shared.icon(for: .unixExecutable)
        // Se guarda ya reducido: el original lleva todas las resoluciones hasta 1024.
        let small = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { source.draw(in: $0); return true }
        cache.setObject(small, forKey: key)
        return small
    }

    /// Solo las apps normales se pueden cerrar desde aquí; nunca el Finder, ni Octo, ni procesos sueltos.
    static func closable(_ app: AppUsage) -> NSRunningApplication? {
        guard !app.isSystem, app.id != ProcessInfo.processInfo.processIdentifier,
              let running = NSRunningApplication(processIdentifier: app.id), running.activationPolicy == .regular,
              running.bundleIdentifier != "com.apple.finder" else { return nil }
        return running
    }
}
