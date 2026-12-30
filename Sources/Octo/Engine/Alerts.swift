import Foundation
import UserNotifications

/// Decide cuándo merece la pena interrumpir: solo problemas que duran, y nunca dos veces seguidas por lo mismo.
struct AlertRules {
    enum Kind: String, CaseIterable { case heat, memory, runaway }

    struct Alert: Equatable {
        var kind: Kind
        var title: String
        var body: String
    }

    /// Segundos que tiene que durar el problema.
    static let patience: [Kind: TimeInterval] = [.heat: 30, .memory: 20, .runaway: 300]
    static let silence: TimeInterval = 1800

    private var since: [Kind: TimeInterval] = [:]
    private var lastSent: [Kind: TimeInterval] = [:]

    mutating func evaluate(_ reading: Reading, apps: AppRanking) -> Alert? {
        let top = apps.byCPU.first { !$0.isSystem }
        let problems: [Kind: Bool] = [
            .heat: reading.severity(.temperature) == .high || reading.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue,
            .memory: reading.memory.pressure == .critical,
            .runaway: (top?.cores ?? 0) > max(2, Double(reading.cpu.cores.count) * 0.5),
        ]
        var result: Alert?
        for kind in Kind.allCases {
            guard problems[kind] == true else { since[kind] = nil; continue }
            let start = since[kind] ?? reading.time
            since[kind] = start
            guard result == nil, reading.time - start >= Self.patience[kind]!,
                  lastSent[kind].map({ reading.time - $0 >= Self.silence }) ?? true else { continue }
            lastSent[kind] = reading.time
            result = message(kind, reading, top, apps)
        }
        return result
    }

    private func message(_ kind: Kind, _ reading: Reading, _ top: AppUsage?, _ apps: AppRanking) -> Alert {
        switch kind {
        case .heat:
            Alert(kind: kind, title: "El Mac está a \(Format.temperature(reading.temperature.cpu))",
                  body: top.map { "\($0.name) es lo que más trabaja: \(Format.number($0.cores, decimals: 1)) núcleos." } ?? "Lleva medio minuto así.")
        case .memory:
            Alert(kind: kind, title: "No queda memoria libre",
                  body: apps.byMemory.first.map { "\($0.name) ocupa \(Format.memory($0.memory)). Cerrarla daría aire." } ?? "macOS está usando el disco como memoria.")
        case .runaway:
            Alert(kind: kind, title: "\(top?.name ?? "Una app") lleva 5 minutos a tope",
                  body: "Usa \(Format.number(top?.cores ?? 0, decimals: 1)) núcleos sin parar. Si no esperabas eso, quizá se ha atascado.")
        }
    }
}

final class AlertCenter {
    private var rules = AlertRules()

    static func requestPermission(_ completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async { completion(granted) }
        }
    }

    func check(_ reading: Reading, apps: AppRanking) {
        guard let alert = rules.evaluate(reading, apps: apps) else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: alert.kind.rawValue, content: content, trigger: nil))
    }
}
