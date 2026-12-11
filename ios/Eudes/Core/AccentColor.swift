import SwiftUI

extension Color {
    /// Initialise une couleur depuis une valeur hexadécimale 0xRRGGBB.
    init(hex: UInt32) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }

    /// Valeur hexadécimale 0xRRGGBB de la couleur.
    var hexValue: UInt32 {
        guard let components = UIColor(self).cgColor.components, components.count >= 3 else { return 0 }
        let r = UInt32(components[0] * 255) & 0xFF
        let g = UInt32(components[1] * 255) & 0xFF
        let b = UInt32(components[2] * 255) & 0xFF
        return (r << 16) | (g << 8) | b
    }
}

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

private func rgbComponents(of color: Color) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
    guard let components = UIColor(color).cgColor.components, components.count >= 3 else { return nil }
    return (components[0], components[1], components[2])
}

private func linearize(_ c: CGFloat) -> CGFloat {
    c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
}

private func relativeLuminance(_ color: Color) -> Double {
    guard let (r, g, b) = rgbComponents(of: color) else { return 0 }
    return 0.2126 * Double(linearize(r)) + 0.7152 * Double(linearize(g)) + 0.0722 * Double(linearize(b))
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
            return AccentColorPreset.all.first(where: { $0.id == id })?.color ?? (theme == .dark ? .white : .black)
        case .custom(let hex):
            return Color(hex: hex)
        }
    }

    func onAccent(theme: ColorScheme) -> Color {
        Self.onAccent(for: resolved(theme: theme))
    }

    static func onAccent(for color: Color) -> Color {
        let lum = relativeLuminance(color)
        let contrastBlack = (lum + 0.05) / 0.05
        let contrastWhite = 1.05 / (lum + 0.05)
        return contrastBlack >= contrastWhite ? .black : .white
    }

    static func contrastRatio(accent: Color, background: Color) -> Double {
        let la = relativeLuminance(accent)
        let lb = relativeLuminance(background)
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
        guard let (r, g, b) = rgbComponents(of: self) else { return 0 }
        return (UInt32(r * 255 + 0.5) << 16) | (UInt32(g * 255 + 0.5) << 8) | UInt32(b * 255 + 0.5)
    }
}
