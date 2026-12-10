import SwiftUI

// MARK: - Couleur d'accentuation personnalisable (issue #128)

struct AccentColorPreset: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let hex: UInt32
    var color: Color { Color(hex: hex) }
    static let all: [AccentColorPreset] = [
        AccentColorPreset(id: "blue",      name: "Bleu",      hex: 0x007AFF),
        AccentColorPreset(id: "indigo",    name: "Indigo",    hex: 0x5856D6),
        AccentColorPreset(id: "purple",    name: "Violet",    hex: 0xAF52DE),
        AccentColorPreset(id: "red",       name: "Rouge",     hex: 0xFF3B30),
        AccentColorPreset(id: "orange",    name: "Orange",    hex: 0xFF9500),
        AccentColorPreset(id: "green",     name: "Vert",      hex: 0x34C759),
        AccentColorPreset(id: "turquoise", name: "Turquoise", hex: 0x30B0C7),
        AccentColorPreset(id: "teal",      name: "Sarcelle",  hex: 0x59ACCB),
        AccentColorPreset(id: "brown",     name: "Marron",    hex: 0xA2845E),
        AccentColorPreset(id: "gray",      name: "Gris",      hex: 0x8E8E93),
    ]
}

enum AccentColor: Equatable, Sendable {
    case system
    case preset(String)
    case custom(UInt32)

    var rawValue: String {
        switch self {
        case .system: return "system"
        case .preset(let id): return "preset:\(id)"
        case .custom(let hex): return String(format: "custom:%06X", hex)
        }
    }

    init?(rawValue: String) {
        if rawValue == "system" || rawValue.isEmpty {
            self = .system
        } else if rawValue.hasPrefix("preset:") {
            self = .preset(String(rawValue.dropFirst("preset:".count)))
        } else if rawValue.hasPrefix("custom:") {
            let hexStr = String(rawValue.dropFirst("custom:".count))
            guard let hex = UInt32(hexStr, radix: 16) else { return nil }
            self = .custom(hex)
        } else {
            return nil
        }
    }

    func resolved(theme: ColorScheme) -> Color {
        switch self {
        case .system:
            return theme == .dark ? .white : Color(hex: 0x171717)
        case .preset(let id):
            return AccentColorPreset.all.first(where: { $0.id == id })?.color
                ?? (theme == .dark ? .white : .black)
        case .custom(let hex):
            return Color(hex: hex)
        }
    }

    func onAccent(theme: ColorScheme) -> Color {
        Self.onAccent(for: resolved(theme: theme))
    }

    static func onAccent(for color: Color) -> Color {
        // Convertir en sRGB pour éviter le crash getRed sur les couleurs wide-gamut (P3).
        let srgb = UIColor(color).cgColor.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil) ?? UIColor(color).cgColor
        let ui = UIColor(cgColor: srgb)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return .white }
        func lin(_ c: CGFloat) -> CGFloat {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
        // Choisir le texte (noir ou blanc) qui a le meilleur contraste avec l'accent.
        let contrastBlack = (luminance + 0.05) / 0.05
        let contrastWhite = 1.05 / (luminance + 0.05)
        return contrastBlack >= contrastWhite ? .black : .white
    }

    static func contrastRatio(accent: Color, background: Color) -> Double {
        func lum(_ c: Color) -> Double {
            let srgb = UIColor(c).cgColor.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil) ?? UIColor(c).cgColor
            let ui = UIColor(cgColor: srgb)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0 }
            func lin(_ v: CGFloat) -> Double {
                let d = Double(v)
                return d <= 0.03928 ? d / 12.92 : pow((d + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
        }
        let la = lum(accent), lb = lum(background)
        let hi = max(la, lb), lo = min(la, lb)
        return (hi + 0.05) / (lo + 0.05)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(uiColor: UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                                    green: CGFloat((hex >> 8) & 255) / 255,
                                    blue: CGFloat(hex & 255) / 255, alpha: 1))
    }

    var hexValue: UInt32 {
        let srgb = UIColor(self).cgColor.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil) ?? UIColor(self).cgColor
        let ui = UIColor(cgColor: srgb)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0 }
        return (UInt32(r * 255 + 0.5) << 16) | (UInt32(g * 255 + 0.5) << 8) | UInt32(b * 255 + 0.5)
    }
}
