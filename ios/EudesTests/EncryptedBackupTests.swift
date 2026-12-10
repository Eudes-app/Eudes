import XCTest
@testable import Eudes

final class EncryptedBackupTests: XCTestCase {

    func testPasswordEntropyBits() {
        XCTAssertEqual(PasswordEntropy.bits(""), 0)
        // "abc" = 3 caractères, alphabet minuscules = 26 → 3 × log2(26) ≈ 14.1 bits
        XCTAssertEqual(PasswordEntropy.bits("abc"), 3 * log2(26), accuracy: 0.1)
        // mot de passe fort
        let strong = "C0rrect-Horse-Battery-Staple!"
        XCTAssertGreaterThan(PasswordEntropy.bits(strong), 70)
    }

    func testPasswordStrength() {
        XCTAssertEqual(PasswordEntropy.strength("abc"), .weak)
        // "abcdefghij1234" = 14 caractères, alphabet 36 (26 minuscules + 10 chiffres) ≈ 72 bits → .strong
        XCTAssertEqual(PasswordEntropy.strength("abcdefghij1234"), .strong)
        XCTAssertEqual(PasswordEntropy.strength("C0rrect-Horse-Battery-Staple!"), .strong)
        // mot de passe vraiment faible
        XCTAssertEqual(PasswordEntropy.strength("aaaa"), .weak)
    }

    func testEncryptDecryptRoundTrip() throws {
        let json = "{\"schemaVersion\":1,\"conversations\":[]}".data(using: .utf8)!
        let password = "C0rrect-Horse-Battery-Staple!"
        let encrypted = try EncryptedBackup.encrypt(jsonData: json, password: password)
        let decrypted = try EncryptedBackup.decrypt(fileData: encrypted, password: password)
        XCTAssertEqual(decrypted, json)
    }

    func testDecryptWrongPassword() throws {
        let json = "{\"test\":true}".data(using: .utf8)!
        let encrypted = try EncryptedBackup.encrypt(jsonData: json, password: "C0rrect-Horse-Battery-Staple!")
        XCTAssertThrowsError(try EncryptedBackup.decrypt(fileData: encrypted, password: "mauvais-mot-de-passe-123")) { error in
            XCTAssertTrue(error is EncryptedBackup.BackupError)
        }
    }

    func testEncryptRejectsWeakPassword() {
        let json = "{}".data(using: .utf8)!
        XCTAssertThrowsError(try EncryptedBackup.encrypt(jsonData: json, password: "abc")) { error in
            guard case EncryptedBackup.BackupError.passwordTooWeak = error else {
                return XCTFail("Attendu passwordTooWeak")
            }
        }
    }

    func testInvalidFileFormat() {
        let garbage = "ceci n'est pas un fichier eudes".data(using: .utf8)!
        XCTAssertThrowsError(try EncryptedBackup.decrypt(fileData: garbage, password: "test-1234567890")) { error in
            guard case EncryptedBackup.BackupError.invalidFileFormat = error else {
                return XCTFail("Attendu invalidFileFormat")
            }
        }
    }

    func testSuggestedFileName() {
        let name = EncryptedBackup.suggestedFileName(date: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(name.hasPrefix("eudes-export-"))
        XCTAssertTrue(name.hasSuffix(".eudesenc"))
    }
}
