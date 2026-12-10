import Foundation

/// Calcul local de l'entropie d'un mot de passe, en bits.
/// Formule : entropie = longueur × log₂(taille de l'alphabet détecté).
/// Aucun appel réseau, aucun dictionnaire externe — le calcul est purement déterministe.
enum PasswordEntropy {

    /// Niveaux d'entropie pour l'affichage de la jauge.
    enum Strength: Int, Sendable, Comparable {
        case weak = 1      // < 40 bits
        case medium = 2    // 40–70 bits
        case strong = 3    // > 70 bits

        static func < (lhs: Strength, rhs: Strength) -> Bool { lhs.rawValue < rhs.rawValue }

        var label: String {
            switch self {
            case .weak: return "Faible"
            case .medium: return "Moyen"
            case .strong: return "Fort"
            }
        }
    }

    /// Taille de l'alphabet détecté dans le mot de passe.
    static func alphabetSize(_ password: String) -> Int {
        var size = 0
        var hasLower = false, hasUpper = false, hasDigit = false, hasSymbol = false
        for scalar in password.unicodeScalars {
            if scalar.properties.isLowercase { hasLower = true }
            else if scalar.properties.isUppercase { hasUpper = true }
            else if scalar.properties.numericType != nil { hasDigit = true }
            else if CharacterSet.punctuationCharacters.contains(scalar) || CharacterSet.symbols.contains(scalar) { hasSymbol = true }
            else { hasSymbol = true } // tout autre caractère compte comme symbole
        }
        if hasLower { size += 26 }
        if hasUpper { size += 26 }
        if hasDigit { size += 10 }
        if hasSymbol { size += 33 } // ~33 symboles courants sur clavier
        return max(size, 1)
    }

    /// Entropie en bits : longueur × log₂(alphabet).
    static func bits(_ password: String) -> Double {
        guard !password.isEmpty else { return 0 }
        let alphabet = alphabetSize(password)
        return Double(password.count) * log2(Double(alphabet))
    }

    /// Niveau de force déduit de l'entropie en bits.
    static func strength(_ password: String) -> Strength {
        let b = bits(password)
        if b < 40 { return .weak }
        if b <= 70 { return .medium }
        return .strong
    }
}
