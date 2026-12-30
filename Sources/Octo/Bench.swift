import AppKit

/// Modo interno (`Octo --bench [carpeta] [cpu,memory…]`): abre la app de verdad, recorre el panel y mide lo que ella misma gasta.
/// Con una carpeta guarda además cómo se ve cada ventana suya.
final class Bench {
    private let delegate: AppDelegate
    private let folder: URL?
    private var metrics: [Metric] = Metric.allCases
    private var steps: [(name: String, seconds: Double, action: () -> Void)] = []
    private let secondsPerTick: Double = {
        var timebase = mach_timebase_info()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom) / 1e9
    }()

    init(_ delegate: AppDelegate, arguments: [String]) {
        self.delegate = delegate
        folder = arguments.first.flatMap { $0.isEmpty ? nil : $0 }.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if arguments.count > 1 { metrics = arguments[1].split(separator: ",").compactMap { Metric(rawValue: String($0)) } }
        setvbuf(stdout, nil, _IOLBF, 0)
    }

    /// La app necesita un momento para arrancar antes de medir nada.
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            self.plan()
            self.next()
        }
    }

    private func plan() {
        let panel = delegate.panel!, button = delegate.statusItem.button
        panel.isPinned = true
        steps = [("barra", 7, {})]
        for metric in metrics {
            steps.append((metric.title, 3.5, {
                // Cada brazo se abre desde cero, para que ninguno herede lo que gastó el anterior.
                panel.close()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { panel.toggle(metric, from: button) }
            }))
        }
        steps.append(("cambiando de brazo", 4, {
            for index in 0..<8 { DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.6) { panel.state.select(Metric.allCases[index]) } }
        }))
        steps.append(("ajustes", 2, { [delegate] in
            panel.close()
            delegate.settings.show()
        }))
        steps.append(("cerrado", 7, { NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.closable) }.forEach { $0.close() } }))
    }

    private func next() {
        guard !steps.isEmpty else { return NSApp.terminate(nil) }
        let step = steps.removeFirst()
        step.action()
        // El primer segundo, el de abrir o cambiar, no cuenta como régimen normal.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            let before = Self.usage(), start = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.asyncAfter(deadline: .now() + step.seconds) { [self] in
                let after = Self.usage(), elapsed = ProcessInfo.processInfo.systemUptime - start
                let cpu = Double(after.ri_user_time + after.ri_system_time - before.ri_user_time - before.ri_system_time) * secondsPerTick / elapsed
                print("\(step.name.padding(toLength: 20, withPad: " ", startingAt: 0)) CPU \(Format.number(cpu * 100, decimals: 2)) % de un núcleo, \(Format.number(Double(after.ri_phys_footprint) / 1_048_576, decimals: 1)) MB, \(Format.number(Double(after.ri_energy_nj - before.ri_energy_nj) / 1e6 / elapsed, decimals: 1)) mW")
                capture(step.name)
                next()
            }
        }
    }

    private static func usage() -> rusage_info_v6 {
        var usage = rusage_info_v6()
        _ = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
        }
        return usage
    }

    /// Una app puede retratar sus propias ventanas sin pedir permiso.
    private func capture(_ name: String) {
        guard let folder else { return }
        typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let create = unsafeBitCast(symbol, to: Create.self)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, window) in NSApp.windows.enumerated() where window.isVisible && window.frame.width > 1 {
            guard let number = UInt32(exactly: window.windowNumber), let image = create(.null, 8, number, 1 << 3)?.takeRetainedValue() else { continue }
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            try? data?.write(to: folder.appendingPathComponent("\(name)-\(index).png"))
        }
    }
}
