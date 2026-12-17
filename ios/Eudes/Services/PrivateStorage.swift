import Foundation
import Security
import CryptoKit

final class PrivateStorage {
    /// The workspace is always the durable part of a save. Persona storage can be
    /// restricted (unreadable, unsupported or preserved sidecar) or fail without
    /// blocking history, stop requests or remote response tracking.
    enum SaveOutcome: Equatable {
        case complete
        case personasNotSaved
    }

    private let directory: URL
    private var file: URL { directory.appendingPathComponent("workspace.json") }
    // Separate from workspace.json so an older version that rewrites the workspace cannot erase personas.
    private var personaFile: URL { directory.appendingPathComponent("personas.json") }
    private var workspaceStagingFile: URL { directory.appendingPathComponent(".workspace.json.next") }
    private var personaStagingFile: URL { directory.appendingPathComponent(".personas.json.next") }
    private var workspaceBackupFile: URL { directory.appendingPathComponent(".workspace.json.prev") }
    private var personaBackupFile: URL { directory.appendingPathComponent(".personas.json.prev") }
    private var transactionFile: URL { directory.appendingPathComponent(".storage-transaction") }
    private(set) var personaFilePreserved = false
    private(set) var personaFileQuarantined = false
    private(set) var personaReadFailed = false
    private(set) var personaMigrationFailed = false
    private(set) var personaRecoveryFailed = false
    private(set) var requiresReload = false
    private let writePersonaData: ((Data, URL) throws -> Void)?

    private struct PersonaSchemaHeader: Decodable {
        var schemaVersion: Int
    }

    private struct TransactionMarker: Codable {
        var schemaVersion = 1
        var previousWorkspaceDigest: String?
        var requiresPersonas: Bool? = nil
        var restorePrevious: Bool? = nil
    }

    private enum TransactionError: Error {
        case recoveryDeferred
    }

    private struct PersonaState: Codable {
        var schemaVersion = 1
        var personas: [Persona]? = nil
        var selectedPersonaID: UUID? = nil
        var conversationPersonaIDs: [String: UUID] = [:]

        init(data: AppData) {
            personas = data.personas
            selectedPersonaID = data.selectedPersonaID
            var links: [String: UUID] = [:]
            for conversation in data.conversations {
                if let personaID = conversation.personaID {
                    links[conversation.id.uuidString] = personaID
                }
            }
            conversationPersonaIDs = links
        }

        func apply(to data: inout AppData) {
            data.personas = personas
            data.selectedPersonaID = selectedPersonaID
            for index in data.conversations.indices {
                data.conversations[index].personaID = conversationPersonaIDs[data.conversations[index].id.uuidString]
            }
        }
    }

    init(directory: URL? = nil, writePersonaData: ((Data, URL) throws -> Void)? = nil) throws {
        self.writePersonaData = writePersonaData
        self.directory = try directory ?? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("EudesPrivate", isDirectory: true)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        try protect(self.directory)
    }

    func load() throws -> AppData {
        personaFilePreserved = false
        personaFileQuarantined = false
        personaReadFailed = false
        personaMigrationFailed = false
        personaRecoveryFailed = false
        recoverPendingSaveIfNeeded()
        guard FileManager.default.fileExists(atPath: file.path) else { return AppData() }
        try protect(file)
        var data = try JSONDecoder().decode(AppData.self, from: Data(contentsOf: file))
        guard data.schemaVersion == 1 else { throw EudesError.storage("Version de données non prises en charge.") }
        if let state = loadPersonaState() {
            state.apply(to: &data)
        } else if personaFilePreserved {
            // An unreadable or unsupported sidecar stays authoritative; stale legacy
            // fields that a fallback workspace may carry must not override it.
            clearLegacyPersonaData(&data)
        } else if hasLegacyPersonaData(data) {
            // Transparent migration from a v1 workspace that still carries persona fields.
            // A migration write failure must not block readable history, and the
            // legacy fields stay in the workspace until the sidecar can be written.
            do {
                try savePersonaState(PersonaState(data: data))
            } catch {
                personaMigrationFailed = true
            }
        }
        return data
    }

    @discardableResult
    func save(_ data: AppData, requirePersonas: Bool = false) throws -> SaveOutcome {
        if requiresReload {
            throw EudesError.storage("Une sauvegarde précédente a été récupérée. Recharge l’application avant d’enregistrer.")
        }
        try clearOldTransactionIfNeeded()
        if requiresReload {
            throw EudesError.storage("Une sauvegarde précédente a été récupérée. Recharge l’application avant d’enregistrer.")
        }
        let strippedWorkspace = try strippedWorkspaceData(data)
        let hasValidPersonaFile = hasValidSchema1PersonaFile()
        // Persona fields live only in personas.json; older versions keep reading
        // the workspace safely. Until a valid sidecar exists, a workspace-only
        // fallback must keep legacy fields so a failed save cannot erase them.
        let workspaceData = hasValidPersonaFile ? strippedWorkspace : try JSONEncoder().encode(data)
        guard !personaFilePreserved, canReplacePersonaFile() else {
            // Strict transactions keep the previous generation instead of publishing
            // a workspace without the persona state they were meant to commit together.
            if !requirePersonas {
                try writeProtected(workspaceData, to: file)
            }
            return .personasNotSaved
        }
        let personaData: Data
        do {
            personaData = try JSONEncoder().encode(PersonaState(data: data))
        } catch {
            if !requirePersonas {
                try writeProtected(workspaceData, to: file)
            }
            return .personasNotSaved
        }

        let hadWorkspace = FileManager.default.fileExists(atPath: file.path)
        // Conflict detection needs the exact previous snapshot: an unreadable
        // workspace must fail before anything is staged or replaced.
        let oldWorkspace = hadWorkspace ? try Data(contentsOf: file) : nil

        if requirePersonas {
            let oldPersona: Data?
            if FileManager.default.fileExists(atPath: personaFile.path) {
                // An existing sidecar must have a readable backup; never treat a
                // read failure as an absent file that rollback could delete.
                oldPersona = try Data(contentsOf: personaFile)
            } else {
                oldPersona = nil
            }
            do {
                try writeProtected(workspaceData, to: workspaceStagingFile)
                try writeProtected(personaData, to: personaStagingFile)
                if let oldWorkspace {
                    try writeProtected(oldWorkspace, to: workspaceBackupFile)
                } else {
                    try? FileManager.default.removeItem(at: workspaceBackupFile)
                }
                if let oldPersona {
                    try writeProtected(oldPersona, to: personaBackupFile)
                } else {
                    try? FileManager.default.removeItem(at: personaBackupFile)
                }
                let marker = TransactionMarker(previousWorkspaceDigest: oldWorkspace.map { digest($0) },
                                               requiresPersonas: true)
                try writeProtected(JSONEncoder().encode(marker), to: transactionFile)
            } catch {
                cleanupTransactionFiles()
                throw error
            }
            do {
                return try finalizePendingTransaction(recovering: false)
            } catch {
                cleanupTransactionFiles()
                throw error
            }
        }

        // Stage both files completely before publishing the commit marker. A failure
        // of the persona sidecar falls back to a durable workspace-only save.
        do {
            try writeProtected(workspaceData, to: workspaceStagingFile)
        } catch {
            cleanupTransactionFiles()
            try writeProtected(workspaceData, to: file)
            return .personasNotSaved
        }
        do {
            try writeProtected(personaData, to: personaStagingFile)
        } catch {
            cleanupTransactionFiles()
            try writeProtected(workspaceData, to: file)
            return .personasNotSaved
        }
        do {
            let marker = TransactionMarker(previousWorkspaceDigest: oldWorkspace.map { digest($0) })
            try writeProtected(JSONEncoder().encode(marker), to: transactionFile)
        } catch {
            cleanupTransactionFiles()
            try writeProtected(workspaceData, to: file)
            do {
                try writePersona(personaData)
                if !hasValidPersonaFile { try? writeProtected(strippedWorkspace, to: file) }
                return .complete
            } catch {
                return .personasNotSaved
            }
        }
        do {
            return try finalizePendingTransaction(recovering: false)
        } catch {
            // The workspace write failed before replacing history; discard staging so
            // nothing can replay on a later launch.
            cleanupTransactionFiles()
            throw error
        }
    }

    private func clearOldTransactionIfNeeded() throws {
        if FileManager.default.fileExists(atPath: transactionFile.path) {
            do {
                if try finalizePendingTransaction(recovering: true) == .personasNotSaved {
                    personaRecoveryFailed = true
                }
                // A new generation was recovered: the caller's AppData is stale.
                requiresReload = true
            } catch TransactionError.recoveryDeferred {
                // Keep the pending generation on disk until its inputs are readable.
                personaRecoveryFailed = true
                throw EudesError.storage("La récupération de l’enregistrement précédent est différée : l’espace de travail est momentanément illisible.")
            } catch {
                cleanupTransactionFiles()
                requiresReload = true
            }
        } else {
            try? FileManager.default.removeItem(at: workspaceStagingFile)
            try? FileManager.default.removeItem(at: personaStagingFile)
            try? FileManager.default.removeItem(at: workspaceBackupFile)
            try? FileManager.default.removeItem(at: personaBackupFile)
        }
    }

    private func recoverPendingSaveIfNeeded() {
        guard FileManager.default.fileExists(atPath: transactionFile.path) else {
            try? FileManager.default.removeItem(at: workspaceStagingFile)
            try? FileManager.default.removeItem(at: personaStagingFile)
            try? FileManager.default.removeItem(at: workspaceBackupFile)
            try? FileManager.default.removeItem(at: personaBackupFile)
            return
        }
        do {
            if try finalizePendingTransaction(recovering: true) == .personasNotSaved {
                personaRecoveryFailed = true
            }
        } catch TransactionError.recoveryDeferred {
            // Keep the marker, stages and backups so a later load or save can retry.
            personaRecoveryFailed = true
        } catch {
            // Never make readable history depend on completing an old transaction.
            cleanupTransactionFiles()
            personaRecoveryFailed = true
        }
    }

    private func finalizePendingTransaction(recovering: Bool) throws -> SaveOutcome {
        let markerData: Data
        do {
            try protect(transactionFile)
            markerData = try Data(contentsOf: transactionFile)
        } catch {
            if recovering { throw TransactionError.recoveryDeferred }
            cleanupTransactionFiles()
            throw error
        }
        guard let marker = try? JSONDecoder().decode(TransactionMarker.self, from: markerData) else {
            // Without a readable marker the staged generation cannot prove it owns
            // the workspace; keep the readable files and discard staging.
            cleanupTransactionFiles()
            if recovering { return .complete }
            throw EudesError.storage("Le marqueur d’enregistrement est illisible.")
        }
        let strict = marker.requiresPersonas == true

        let stagedWorkspace: Data?
        if FileManager.default.fileExists(atPath: workspaceStagingFile.path) {
            do {
                try protect(workspaceStagingFile)
                stagedWorkspace = try Data(contentsOf: workspaceStagingFile)
            } catch {
                if recovering { throw TransactionError.recoveryDeferred }
                cleanupTransactionFiles()
                throw error
            }
        } else {
            stagedWorkspace = nil
            if !recovering {
                cleanupTransactionFiles()
                throw EudesError.storage("L’enregistrement de l’espace de travail est incomplet.")
            }
        }
        let stagedPersona: Data?
        if FileManager.default.fileExists(atPath: personaStagingFile.path) {
            do {
                try protect(personaStagingFile)
                stagedPersona = try Data(contentsOf: personaStagingFile)
            } catch {
                if recovering { throw TransactionError.recoveryDeferred }
                cleanupTransactionFiles()
                throw error
            }
        } else {
            stagedPersona = nil
        }

        let currentWorkspace: Data?
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                try protect(file)
                currentWorkspace = try Data(contentsOf: file)
            } catch {
                // An unreadable current workspace is not an absent one: keep a pending
                // transaction intact so recovery can retry once the file is readable.
                if recovering { throw TransactionError.recoveryDeferred }
                cleanupTransactionFiles()
                throw error
            }
        } else {
            currentWorkspace = nil
        }
        let personaFileExists = FileManager.default.fileExists(atPath: personaFile.path)
        var currentPersona: Data?
        if personaFileExists {
            do {
                try protect(personaFile)
                currentPersona = try Data(contentsOf: personaFile)
            } catch {
                if recovering { throw TransactionError.recoveryDeferred }
                if strict {
                    cleanupTransactionFiles()
                    throw error
                }
                // An ordinary live save may still publish its validated workspace.
                currentPersona = nil
            }
        } else {
            currentPersona = nil
        }
        let canReplacePersona = !personaFileExists
            || (currentPersona.map { isSchema1PersonaData($0) } ?? false)

        let currentDigest = currentWorkspace.map { digest($0) }
        let stagedDigest = stagedWorkspace.map { digest($0) }
        let strippedStaged: Data? = stagedWorkspace.flatMap { staged in
            guard let decoded = try? JSONDecoder().decode(AppData.self, from: staged),
                  hasLegacyPersonaData(decoded) else { return nil }
            return try? strippedWorkspaceData(decoded)
        }
        let strippedStagedDigest = strippedStaged.map { digest($0) }
        let personaMatchesStaged = stagedPersona != nil && currentPersona == stagedPersona
        let workspaceMatchesPrevious = currentDigest == marker.previousWorkspaceDigest
        let workspaceMatchesStaged = stagedDigest != nil && currentDigest == stagedDigest
        let workspaceMatchesStripped = strippedStagedDigest != nil && currentDigest == strippedStagedDigest

        if strict, marker.restorePrevious == true {
            do {
                // Restore the workspace only while it still belongs to this transaction;
                // history written by another version in the meantime must survive.
                if workspaceMatchesPrevious || workspaceMatchesStaged || workspaceMatchesStripped {
                    try restoreStrictWorkspaceBackup()
                }
                // Undo only this transaction's sidecar publication and never replace
                // an unsupported sidecar written by another version. Validate the
                // already-read bytes so a later read failure cannot drop the backup.
                if let stagedPersona, let currentPersona,
                   currentPersona == stagedPersona, isSchema1PersonaData(currentPersona) {
                    try restoreStrictPersonaBackup()
                }
            } catch {
                if recovering { throw TransactionError.recoveryDeferred }
                throw error
            }
            cleanupTransactionFiles()
            return .personasNotSaved
        }

        // A transaction whose workspace was already stripped after publishing both
        // files is fully committed; confirm the sidecar too before clearing the marker.
        if workspaceMatchesStripped, personaMatchesStaged {
            cleanupTransactionFiles()
            return .complete
        }

        if strict {
            let canComplete = stagedWorkspace != nil && stagedPersona != nil
                && (workspaceMatchesPrevious || workspaceMatchesStaged)
            guard canComplete else {
                if !recovering {
                    cleanupTransactionFiles()
                    throw EudesError.storage("L’espace de travail a changé pendant l’enregistrement.")
                }
                // Newer history written by another version must be preserved, but undo
                // this transaction's sidecar publication so it does not alter that history.
                if let stagedPersona, let currentPersona,
                   currentPersona == stagedPersona, isSchema1PersonaData(currentPersona) {
                    do {
                        try restoreStrictPersonaBackup()
                    } catch {
                        throw TransactionError.recoveryDeferred
                    }
                }
                cleanupTransactionFiles()
                return .personasNotSaved
            }
            if let stagedPersona {
                guard canReplacePersona else {
                    // Keep an unsupported sidecar intact and report the recovery failure.
                    cleanupTransactionFiles()
                    return .personasNotSaved
                }
                do {
                    try writePersona(stagedPersona)
                } catch {
                    if let rollbackError = attemptStrictRollback(marker: marker) {
                        if recovering { throw TransactionError.recoveryDeferred }
                        throw rollbackError
                    }
                    cleanupTransactionFiles()
                    return .personasNotSaved
                }
            }
            do {
                if let stagedWorkspace {
                    try writeProtected(stagedWorkspace, to: file)
                    if let strippedStaged {
                        try writeProtected(strippedStaged, to: file)
                    }
                }
            } catch {
                let writeError = error
                if let rollbackError = attemptStrictRollback(marker: marker) {
                    if recovering { throw TransactionError.recoveryDeferred }
                    throw rollbackError
                }
                cleanupTransactionFiles()
                if recovering { return .personasNotSaved }
                throw writeError
            }
            cleanupTransactionFiles()
            return .complete
        }

        var workspaceApplied = false
        var appliedWorkspaceData: Data?
        if let stagedWorkspace {
            let shouldApply = workspaceMatchesPrevious || workspaceMatchesStaged
            // A workspace saved by an older version after the interruption is newer
            // history than the staged snapshot and must not be overwritten.
            if shouldApply {
                try writeProtected(stagedWorkspace, to: file)
                workspaceApplied = true
                appliedWorkspaceData = stagedWorkspace
            } else if !recovering {
                cleanupTransactionFiles()
                throw EudesError.storage("L’espace de travail a changé pendant l’enregistrement.")
            }
        }
        var outcome: SaveOutcome = .complete
        var personaPublished = false
        if let stagedPersona {
            // Never publish staged personas without their workspace: PersonaState.apply
            // clears links absent from that snapshot, which would drop newer links.
            if workspaceApplied {
                guard canReplacePersona else {
                    cleanupTransactionFiles()
                    return .personasNotSaved
                }
                do {
                    try writePersona(stagedPersona)
                    personaPublished = true
                } catch {
                    // The workspace is already durable; keep it and drop the persona
                    // staging so a later launch cannot replay it unexpectedly.
                    outcome = .personasNotSaved
                }
            } else {
                outcome = .personasNotSaved
            }
        }
        if personaPublished, let appliedWorkspaceData,
           let decoded = try? JSONDecoder().decode(AppData.self, from: appliedWorkspaceData),
           hasLegacyPersonaData(decoded),
           let stripped = try? strippedWorkspaceData(decoded) {
            // The sidecar now owns persona state; keep the workspace free of it.
            try? writeProtected(stripped, to: file)
        }
        cleanupTransactionFiles()
        return outcome
    }

    private func attemptStrictRollback(marker: TransactionMarker) -> Error? {
        var failure: Error?
        do {
            var updated = marker
            updated.restorePrevious = true
            try writeProtected(JSONEncoder().encode(updated), to: transactionFile)
        } catch {
            failure = error
        }
        do {
            try restoreStrictBackup()
        } catch {
            failure = failure ?? error
        }
        return failure
    }

    private func removeIfExists(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func restoreStrictWorkspaceBackup() throws {
        if FileManager.default.fileExists(atPath: workspaceBackupFile.path) {
            let data = try Data(contentsOf: workspaceBackupFile)
            try writeProtected(data, to: file)
        } else {
            try removeIfExists(file)
        }
    }

    private func restoreStrictPersonaBackup() throws {
        if FileManager.default.fileExists(atPath: personaBackupFile.path) {
            let data = try Data(contentsOf: personaBackupFile)
            try writeProtected(data, to: personaFile)
        } else {
            try removeIfExists(personaFile)
        }
    }

    private func restoreStrictBackup() throws {
        try restoreStrictWorkspaceBackup()
        try restoreStrictPersonaBackup()
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func canReplacePersonaFile() -> Bool {
        guard FileManager.default.fileExists(atPath: personaFile.path) else { return true }
        return hasValidSchema1PersonaFile()
    }

    private func hasValidSchema1PersonaFile() -> Bool {
        guard let data = try? Data(contentsOf: personaFile) else { return false }
        return isSchema1PersonaData(data)
    }

    private func isSchema1PersonaData(_ data: Data) -> Bool {
        guard let state = try? JSONDecoder().decode(PersonaState.self, from: data) else { return false }
        return state.schemaVersion == 1
    }

    private func strippedWorkspaceData(_ data: AppData) throws -> Data {
        var workspace = data
        workspace.personas = nil
        workspace.selectedPersonaID = nil
        for index in workspace.conversations.indices {
            workspace.conversations[index].personaID = nil
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(workspace)
    }

    private func clearLegacyPersonaData(_ data: inout AppData) {
        data.personas = nil
        data.selectedPersonaID = nil
        for index in data.conversations.indices {
            data.conversations[index].personaID = nil
        }
    }

    private func cleanupTransactionFiles() {
        try? FileManager.default.removeItem(at: transactionFile)
        try? FileManager.default.removeItem(at: workspaceStagingFile)
        try? FileManager.default.removeItem(at: personaStagingFile)
        try? FileManager.default.removeItem(at: workspaceBackupFile)
        try? FileManager.default.removeItem(at: personaBackupFile)
    }

    private func writePersona(_ personaData: Data) throws {
        if let writePersonaData {
            try writePersonaData(personaData, personaFile)
        } else {
            try writeProtected(personaData, to: personaFile)
        }
        personaMigrationFailed = false
    }

    private func writeProtected(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        try protect(url)
    }

    private func hasLegacyPersonaData(_ data: AppData) -> Bool {
        data.personas != nil || data.selectedPersonaID != nil
            || data.conversations.contains { $0.personaID != nil }
    }

    private func loadPersonaState() -> PersonaState? {
        guard FileManager.default.fileExists(atPath: personaFile.path) else { return nil }
        let data: Data
        do {
            try protect(personaFile)
            data = try Data(contentsOf: personaFile)
        } catch {
            // Transient read or protection error: keep the file in place and history readable.
            personaFilePreserved = true
            personaReadFailed = true
            return nil
        }
        do {
            let header = try JSONDecoder().decode(PersonaSchemaHeader.self, from: data)
            guard header.schemaVersion == 1 else {
                // Check the version before decoding fields: an unknown schema is
                // authoritative, even when its shape differs from schema 1.
                personaFilePreserved = true
                return nil
            }
        } catch {
            if quarantinePersonaFile() {
                personaFileQuarantined = true
            } else {
                personaFilePreserved = true
            }
            return nil
        }
        do {
            return try JSONDecoder().decode(PersonaState.self, from: data)
        } catch {
            if quarantinePersonaFile() {
                personaFileQuarantined = true
            } else {
                personaFilePreserved = true
            }
            return nil
        }
    }

    /// Retry a sidecar read that failed while protected data was unavailable.
    /// Applies the recovered state to the current history before allowing writes.
    func retryPersonaRead(into data: inout AppData) -> Bool {
        guard personaReadFailed, personaFilePreserved else { return false }
        personaReadFailed = false
        personaFilePreserved = false
        if let state = loadPersonaState() {
            state.apply(to: &data)
            return true
        }
        return false
    }

    private func quarantinePersonaFile() -> Bool {
        guard FileManager.default.fileExists(atPath: personaFile.path) else { return true }
        let backup = directory.appendingPathComponent("personas.corrupt-\(UUID().uuidString).json")
        do {
            try FileManager.default.moveItem(at: personaFile, to: backup)
            try? protect(backup)
            return true
        } catch {
            if (try? FileManager.default.copyItem(at: personaFile, to: backup)) != nil {
                try? protect(backup)
                return true
            }
            return false
        }
    }

    private func savePersonaState(_ state: PersonaState) throws {
        try writePersona(try JSONEncoder().encode(state))
    }

    private func protect(_ value: URL) throws {
        var url = value
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }
}

struct KeychainStore {
    private let service = "fr.eudes.local.api-keys"

    private func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString,
         kSecAttrSynchronizable as String: false]
    }

    func read(_ id: UUID) throws -> String {
        var attributes = query(id)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &item)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else { throw EudesError.keychain(status) }
        return value
    }

    func write(_ value: String, for id: UUID) throws {
        if value.isEmpty { try delete(id); return }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(query(id) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let insert = query(id).merging(attributes) { _, new in new }
            let result = SecItemAdd(insert as CFDictionary, nil)
            guard result == errSecSuccess else { throw EudesError.keychain(result) }
        } else if status != errSecSuccess { throw EudesError.keychain(status) }
    }

    func delete(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw EudesError.keychain(status) }
    }
}
