import Foundation
import Security
import CryptoKit

final class PrivateStorage {
    private let directory: URL
    private var file: URL { directory.appendingPathComponent("workspace.json") }
    // Separate from workspace.json so an older version that rewrites the workspace cannot erase personas.
    private var personaFile: URL { directory.appendingPathComponent("personas.json") }
    private var workspaceStagingFile: URL { directory.appendingPathComponent(".workspace.json.next") }
    private var personaStagingFile: URL { directory.appendingPathComponent(".personas.json.next") }
    private var transactionFile: URL { directory.appendingPathComponent(".storage-transaction") }
    private var preservePersonaFile = false

    private struct TransactionMarker: Codable {
        var schemaVersion = 1
        var previousWorkspaceDigest: String?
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

    init(directory: URL? = nil) throws {
        self.directory = try directory ?? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("EudesPrivate", isDirectory: true)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        try protect(self.directory)
    }

    func load() throws -> AppData {
        preservePersonaFile = false
        try recoverPendingSaveIfNeeded()
        guard FileManager.default.fileExists(atPath: file.path) else { return AppData() }
        try protect(file)
        var data = try JSONDecoder().decode(AppData.self, from: Data(contentsOf: file))
        guard data.schemaVersion == 1 else { throw EudesError.storage("Version de données non prise en charge.") }
        if let state = loadPersonaState() {
            state.apply(to: &data)
        } else if !preservePersonaFile, hasLegacyPersonaData(data) {
            // Transparent migration from a v1 workspace that still carries persona fields.
            // A migration write failure must not block readable history.
            try? savePersonaState(PersonaState(data: data))
        }
        return data
    }

    func save(_ data: AppData) throws {
        try recoverPendingSaveIfNeeded()
        // Persona fields live only in personas.json; older versions keep reading the workspace safely.
        var workspace = data
        workspace.personas = nil
        workspace.selectedPersonaID = nil
        for index in workspace.conversations.indices {
            workspace.conversations[index].personaID = nil
        }
        let workspaceData = try JSONEncoder().encode(workspace)
        guard !preservePersonaFile, canReplacePersonaFile() else {
            // Keep an unsupported or unquarantined persona file intact; history stays writable.
            try writeProtected(workspaceData, to: file)
            return
        }
        let personaData = try JSONEncoder().encode(PersonaState(data: data))
        let hadWorkspace = FileManager.default.fileExists(atPath: file.path)
        let hadPersona = FileManager.default.fileExists(atPath: personaFile.path)
        // A failed snapshot read must abort before staging: treating it as an absent
        // workspace would make conflict detection skip the requested workspace write.
        let oldWorkspace = hadWorkspace ? try Data(contentsOf: file) : nil
        let oldPersona = hadPersona ? try Data(contentsOf: personaFile) : nil

        // Stage both files completely before publishing the commit marker. Recovery
        // completes every staged file, so a crash never exposes a mixed snapshot.
        do {
            try writeProtected(workspaceData, to: workspaceStagingFile)
            try writeProtected(personaData, to: personaStagingFile)
            let marker = TransactionMarker(previousWorkspaceDigest: oldWorkspace.map { digest($0) })
            try writeProtected(JSONEncoder().encode(marker), to: transactionFile)
        } catch {
            cleanupTransactionFiles()
            throw error
        }
        do {
            try finalizePendingTransaction()
        } catch {
            restoreAfterFailedCommit(workspace: oldWorkspace, hadWorkspace: hadWorkspace,
                                     persona: oldPersona, hadPersona: hadPersona)
            throw error
        }
    }

    private func recoverPendingSaveIfNeeded() throws {
        if FileManager.default.fileExists(atPath: transactionFile.path) {
            try finalizePendingTransaction()
        } else {
            try? FileManager.default.removeItem(at: workspaceStagingFile)
            try? FileManager.default.removeItem(at: personaStagingFile)
        }
    }

    private func finalizePendingTransaction() throws {
        try protect(transactionFile)
        let marker = try? JSONDecoder().decode(TransactionMarker.self, from: Data(contentsOf: transactionFile))
        if FileManager.default.fileExists(atPath: workspaceStagingFile.path) {
            try protect(workspaceStagingFile)
            let staged = try Data(contentsOf: workspaceStagingFile)
            var shouldApply = true
            if let marker {
                let currentDigest = (try? Data(contentsOf: file)).map { digest($0) }
                shouldApply = currentDigest == marker.previousWorkspaceDigest
                    || currentDigest == digest(staged)
            }
            // A workspace saved by an older version after the interruption is newer
            // history than the staged snapshot and must not be overwritten.
            if shouldApply {
                try writeProtected(staged, to: file)
            }
        }
        if FileManager.default.fileExists(atPath: personaStagingFile.path) {
            try protect(personaStagingFile)
            try writeProtected(Data(contentsOf: personaStagingFile), to: personaFile)
        }
        cleanupTransactionFiles()
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func canReplacePersonaFile() -> Bool {
        guard FileManager.default.fileExists(atPath: personaFile.path) else { return true }
        guard let data = try? Data(contentsOf: personaFile),
              let state = try? JSONDecoder().decode(PersonaState.self, from: data) else { return false }
        return state.schemaVersion == 1
    }

    private func restoreAfterFailedCommit(workspace: Data?, hadWorkspace: Bool,
                                          persona: Data?, hadPersona: Bool) {
        var complete = true
        do {
            if let workspace {
                try writeProtected(workspace, to: file)
            } else if !hadWorkspace {
                try? FileManager.default.removeItem(at: file)
            }
            if let persona {
                try writeProtected(persona, to: personaFile)
            } else if !hadPersona {
                try? FileManager.default.removeItem(at: personaFile)
            }
        } catch {
            complete = false
        }
        if complete { cleanupTransactionFiles() }
    }

    private func cleanupTransactionFiles() {
        try? FileManager.default.removeItem(at: transactionFile)
        try? FileManager.default.removeItem(at: workspaceStagingFile)
        try? FileManager.default.removeItem(at: personaStagingFile)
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
            preservePersonaFile = true
            return nil
        }
        do {
            let state = try JSONDecoder().decode(PersonaState.self, from: data)
            guard state.schemaVersion == 1 else {
                // An unknown schema is authoritative and must not be replaced by defaults.
                preservePersonaFile = true
                return nil
            }
            return state
        } catch {
            if !quarantinePersonaFile() {
                preservePersonaFile = true
            }
            return nil
        }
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
        try writeProtected(JSONEncoder().encode(state), to: personaFile)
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
