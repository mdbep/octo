import AppKit
import SwiftUI

/// Colores de Octo. La piel va del agua fría al coral, como un pulpo que cambia de color.
enum Theme {
    struct RGB: Equatable {
        var r: Double, g: Double, b: Double

        init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }

        init(hex: UInt32) {
            self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255)
        }

        var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        var color: Color { Color(.sRGB, red: r, green: g, blue: b) }

        private static func toLinear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        private static func toGamma(_ v: Double) -> Double { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }

        /// Mezcla en OKLab: los tonos intermedios salen limpios, sin pasar por el gris.
        func mixed(with other: RGB, _ amount: Double) -> RGB {
            func lab(_ c: RGB) -> (Double, Double, Double) {
                let r = Self.toLinear(c.r), g = Self.toLinear(c.g), b = Self.toLinear(c.b)
                let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
                let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
                let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
                return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                        1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                        0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
            }
            let a = lab(self), b = lab(other), t = Scale.clamp(amount)
            let L = a.0 + (b.0 - a.0) * t, A = a.1 + (b.1 - a.1) * t, B = a.2 + (b.2 - a.2) * t
            let l = pow(L + 0.3963377774 * A + 0.2158037573 * B, 3)
            let m = pow(L - 0.1055613458 * A - 0.0638541728 * B, 3)
            let s = pow(L - 0.0894841775 * A - 1.2914855480 * B, 3)
            return RGB(Scale.clamp(Self.toGamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s)),
                       Scale.clamp(Self.toGamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s)),
                       Scale.clamp(Self.toGamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)))
        }
    }

    /// Agua, arena y coral: calma, carga y aviso.
    static let water = RGB(hex: 0x2C9A9B)
    static let kelp = RGB(hex: 0x5FA660)
    static let sand = RGB(hex: 0xDB9A3F)
    static let coral = RGB(hex: 0xE2543B)
    static let ivory = RGB(hex: 0xFFEFD6)
    static let ink = RGB(hex: 0x14242B)

    /// Color de la piel según el calor, de 0 (fresco) a 1 (ardiendo): agua, alga, arena y coral.
    /// Sin el alga, la mezcla de agua y arena pasa por un caqui de pulpo enfermo.
    static func skin(heat: Double) -> RGB {
        let stops: [(heat: Double, color: RGB)] = [(0.08, water), (0.32, kelp), (0.62, sand), (1, coral)]
        guard let next = stops.firstIndex(where: { heat < $0.heat }) else { return coral }
        guard next > 0 else { return water }
        let from = stops[next - 1], to = stops[next]
        return from.color.mixed(with: to.color, (heat - from.heat) / (to.heat - from.heat))
    }

    static func tint(_ severity: Severity) -> RGB {
        switch severity {
        case .calm: water
        case .busy: sand
        case .high: coral
        }
    }

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

// MARK: - Colores de las gráficas

extension Theme {
    /// Serie principal y secundaria, comprobadas para daltonismo y contraste en claro y en oscuro.
    static let series = adaptive(light: RGB(hex: 0x00908F), dark: RGB(hex: 0x14ABA9))
    static let seriesAlt = adaptive(light: RGB(hex: 0x7566C8), dark: RGB(hex: 0x9686E8))

    /// Colores de aviso. Nunca van solos: siempre acompañan a un texto o a un símbolo.
    static func signal(_ severity: Severity) -> Color {
        switch severity {
        case .calm: series
        case .busy: adaptive(light: RGB(hex: 0xB4761C), dark: RGB(hex: 0xE5A94F))
        case .high: adaptive(light: RGB(hex: 0xC93F27), dark: RGB(hex: 0xF07A62))
        }
    }

    static let fill = Color.primary.opacity(0.07)
    static let fillStrong = Color.primary.opacity(0.12)
    static let hairline = Color.primary.opacity(0.09)

    static func adaptive(light: RGB, dark: RGB) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark.nsColor : light.nsColor })
    }
}
