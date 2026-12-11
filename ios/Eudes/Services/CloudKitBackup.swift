import Foundation
import CloudKit

/// Service de sauvegarde iCloud native via CloudKit standard (issue #112, Option B).
/// ATTENTION : pas de chiffrement de bout en bout côté app — Apple détient les clés de chiffrement.
/// L'utilisateur doit consentir explicitement (voir BackupSettingsView feuille de consentement).
/// Désactivé par défaut.
@MainActor
final class CloudKitBackup: ObservableObject {

    /// États possibles de la sauvegarde iCloud.
    enum SyncState: String, Sendable {
        case notConfigured = "Non configurée — aucune donnée n'a quitté l'appareil."
        case active = "Active — synchronisation via iCloud (CloudKit standard, clés Apple)."
        case disabled = "Désactivée — aucune nouvelle donnée envoyée."
        case error = "Erreur de synchronisation."
    }

    @Published private(set) var state: SyncState = .notConfigured
    @Published private(set) var isEnabled: Bool = false

    private let container: CKContainer
    private let database: CKDatabase
    private static let recordType = "EudesBackup"
    private static let recordID = CKRecord.ID(recordName: "latest-backup")

    init(container: CKContainer = .default()) {
        self.container = container
        self.database = container.privateCloudDatabase
    }

    /// Vérifie le statut du compte iCloud.
    func checkAccountStatus() async -> CKAccountStatus {
        (try? await container.accountStatus()) ?? .couldNotDetermine
    }

    /// Active la sauvegarde iCloud (appelé après consentement explicite).
    func enable() async throws {
        let status = await checkAccountStatus()
        guard status == .available else {
            state = .error
            throw CloudKitBackupError.accountUnavailable
        }
        isEnabled = true
        state = .notConfigured // sera mis à .active après un upload réussi
    }

    /// Désactive la sauvegarde iCloud.
    func disable() {
        isEnabled = false
        state = .disabled
    }

    /// Pousse l'historique sérialisé (JSON) vers CloudKit dans la base privée.
    /// Crée le record s'il n'existe pas encore, sinon le met à jour.
    func uploadBackup(jsonData: Data) async throws {
        guard isEnabled else { return }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("eudes-backup-\(UUID().uuidString).json")
        try jsonData.write(to: tempURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let asset = CKAsset(fileURL: tempURL)
        let record: CKRecord
        do {
            record = try await database.record(for: Self.recordID)
        } catch let error as CKError where error.code == .unknownItem {
            // Le record n'existe pas encore : on le crée.
            record = CKRecord(recordType: Self.recordType, recordID: Self.recordID)
        }
        record["payload"] = asset
        record["schemaVersion"] = 1
        record["uploadedAt"] = Date()
        _ = try await database.save(record)
        state = .active
    }

    /// Télécharge le dernier backup depuis CloudKit.
    func downloadBackup() async throws -> Data {
        let record = try await database.record(for: Self.recordID)
        guard let asset = record["payload"] as? CKAsset,
              let url = asset.fileURL,
              let data = try? Data(contentsOf: url) else {
            throw CloudKitBackupError.noBackupFound
        }
        return data
    }
}

enum CloudKitBackupError: Error, LocalizedError {
    case accountUnavailable
    case noBackupFound
    case syncFailed

    var errorDescription: String? {
        switch self {
        case .accountUnavailable: return "Aucun compte iCloud disponible sur cet appareil."
        case .noBackupFound: return "Aucune sauvegarde trouvée sur iCloud."
        case .syncFailed: return "Échec de la synchronisation iCloud."
        }
    }
}
