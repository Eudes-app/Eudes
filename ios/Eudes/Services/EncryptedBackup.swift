import Foundation
import CryptoKit
import Security

/// Service de chiffrement/déchiffrement pour l'export chiffré de l'historique (issue #112, Option A).
/// Chiffrement symétrique AES-256-GCM via CryptoKit, clé dérivée du mot de passe par PBKDF2-HMAC-SHA256.
/// Le mot de passe n'est jamais stocké ; le sel et le nonce sont embarqués dans le fichier exporté.
enum EncryptedBackup {

    /// Erreurs possibles lors du chiffrement/déchiffrement.
    enum BackupError: Error, LocalizedError {
        case emptyPassword
        case passwordTooWeak(minBits: Double)
        case encryptionFailed
        case decryptionFailed
        case wrongPassword
        case invalidFileFormat
        case fileTooLarge

        var errorDescription: String? {
            switch self {
            case .emptyPassword:
                return "Le mot de passe ne peut pas être vide."
            case .passwordTooWeak(let minBits):
                return "Mot de passe trop faible (minimum \(Int(minBits)) bits d'entropie requis)."
            case .encryptionFailed:
                return "Échec du chiffrement."
            case .decryptionFailed:
                return "Échec du déchiffrement."
            case .wrongPassword:
                return "Mot de passe incorrect."
            case .invalidFileFormat:
                return "Ce fichier n'est pas un export Eudes chiffré valide."
            case .fileTooLarge:
                return "Le fichier est trop volumineux."
            }
        }
    }

    /// En-tête magique du format de fichier .eudesenc
    private static let magic = "EUDESENC1".data(using: .utf8)!
    /// Nombre d'itérations PBKDF2 (OWASP recommande 600 000 pour SHA-256 en 2023+)
    private static let pbkdf2Iterations = 600_000
    /// Taille du sel en octets
    private static let saltSize = 16
    /// Taille du nonce GCM en octets (recommandé : 12)
    private static let nonceSize = 12
    /// Entropie minimale requise pour le mot de passe (bits)
    static let minimumEntropyBits: Double = 40
    /// Taille maximale d'un fichier d'export (500 Mo)
    static let maxFileSize = 500 * 1024 * 1024

    // MARK: - Dérivation de clé (PBKDF2-HMAC-SHA256 via Security)

    /// Dérive une clé AES-256 à partir du mot de passe et du sel via PBKDF2-HMAC-SHA256.
    static func deriveKey(password: String, salt: Data, iterations: Int = pbkdf2Iterations) throws -> SymmetricKey {
        guard let passwordData = password.data(using: .utf8) else { throw BackupError.emptyPassword }
        var derivedKeyData = Data(repeating: 0, count: 32) // AES-256 = 32 octets
        let result = derivedKeyData.withUnsafeMutableBytes { derivedKeyBytes in
            salt.withUnsafeBytes { saltBytes in
                passwordData.withUnsafeBytes { passwordBytes in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.bindMemory(to: Int8.self).baseAddress.map { UnsafePointer($0) } ?? nil,
                        passwordData.count,
                        saltBytes.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        derivedKeyBytes.bindMemory(to: UInt8.self).baseAddress,
                        derivedKeyData.count
                    )
                }
            }
        }
        guard result == kCCSuccess else { throw BackupError.encryptionFailed }
        return SymmetricKey(data: derivedKeyData)
    }

    // MARK: - Chiffrement

    /// Chiffre les données JSON de l'historique avec le mot de passe.
    /// Retourne le fichier .eudesenc complet (magic + sel + nonce + ciphertext + tag).
    /// - Parameters:
    ///   - jsonData: les données JSON à chiffrer (AppData sérialisé)
    ///   - password: le mot de passe utilisateur (minimum 40 bits d'entropie requis)
    /// - Returns: les octets du fichier chiffré
    static func encrypt(jsonData: Data, password: String) throws -> Data {
        let entropy = PasswordEntropy.bits(password)
        guard entropy >= minimumEntropyBits else {
            throw BackupError.passwordTooWeak(minBits: minimumEntropyBits)
        }
        let salt = Data.randomBytes(count: saltSize)
        let key = try deriveKey(password: password, salt: salt)
        let nonce = try AES.GCM.Nonce(data: Data.randomBytes(count: nonceSize))
        let sealed = try AES.GCM.seal(jsonData, using: key, nonce: nonce)
        var output = Data()
        output.append(magic)
        output.append(salt)
        output.append(sealed.nonce.withUnsafeBytes { Data($0) })
        output.append(sealed.ciphertext)
        output.append(sealed.tag)
        return output
    }

    // MARK: - Déchiffrement

    /// Déchiffre un fichier .eudesenc avec le mot de passe.
    /// - Parameters:
    ///   - fileData: les octets du fichier .eudesenc
    ///   - password: le mot de passe
    /// - Returns: les données JSON déchiffrées
    static func decrypt(fileData: Data, password: String) throws -> Data {
        guard fileData.count > magic.count + saltSize + nonceSize + 16 else {
            throw BackupError.invalidFileFormat
        }
        guard fileData.prefix(magic.count) == magic else {
            throw BackupError.invalidFileFormat
        }
        var offset = magic.count
        let salt = fileData.subdata(in: offset..<offset + saltSize)
        offset += saltSize
        let nonceData = fileData.subdata(in: offset..<offset + nonceSize)
        offset += nonceSize
        let tagSize = 16
        guard fileData.count > offset + tagSize else { throw BackupError.invalidFileFormat }
        let ciphertext = fileData.subdata(in: offset..<fileData.count - tagSize)
        let tag = fileData.suffix(tagSize)

        let key = try deriveKey(password: password, salt: salt)
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let sealed = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        do {
            return try AES.GCM.open(sealed, using: key)
        } catch {
            throw BackupError.wrongPassword
        }
    }

    // MARK: - Helpers

    /// Génère des octets aléatoires cryptographiquement sûrs.
    static func randomBytes(count: Int) -> Data {
        var data = Data(count: count)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        return data
    }

    /// Nom de fichier d'export suggéré, ex. eudes-export-2026-12-09.eudesenc
    static func suggestedFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return "eudes-export-\(formatter.string(from: date)).eudesenc"
    }
}

// MARK: - CommonCrypto bridge
import CommonCrypto

private extension Data {
    static func randomBytes(count: Int) -> Data {
        var data = Data(count: count)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        return data
    }
}
