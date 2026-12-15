import Foundation
import Security

struct PrivateStorage {
    private let directory: URL
    private var file: URL { directory.appendingPathComponent("workspace.json") }
    // Separate from workspace.json so an older version that rewrites the workspace cannot erase personas.
    private var personaFile: URL { directory.appendingPathComponent("personas.json") }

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
        guard FileManager.default.fileExists(atPath: file.path) else { return AppData() }
        try protect(file)
        var data = try JSONDecoder().decode(AppData.self, from: Data(contentsOf: file))
        guard data.schemaVersion == 1 else { throw EudesError.storage("Version de données non prise en charge.") }
        if let state = try loadPersonaState() {
            state.apply(to: &data)
        } else if hasLegacyPersonaData(data) {
            // Transparent migration from a v1 workspace that still carries persona fields.
            try savePersonaState(PersonaState(data: data))
        }
        return data
    }

    func save(_ data: AppData) throws {
        // A temporary write followed by an atomic rename; protected from creation.
        // Persona fields live only in personas.json; older versions keep reading the workspace safely.
        var workspace = data
        workspace.personas = nil
        workspace.selectedPersonaID = nil
        for index in workspace.conversations.indices {
            workspace.conversations[index].personaID = nil
        }
        let encoded = try JSONEncoder().encode(workspace)
        try encoded.write(to: file, options: [.atomic, .completeFileProtection])
        try protect(file)
        try savePersonaState(PersonaState(data: data))
    }

    private func hasLegacyPersonaData(_ data: AppData) -> Bool {
        data.personas != nil || data.selectedPersonaID != nil
            || data.conversations.contains { $0.personaID != nil }
    }

    private func loadPersonaState() throws -> PersonaState? {
        guard FileManager.default.fileExists(atPath: personaFile.path) else { return nil }
        try protect(personaFile)
        let state = try JSONDecoder().decode(PersonaState.self, from: Data(contentsOf: personaFile))
        guard state.schemaVersion == 1 else { throw EudesError.storage("Version de données non prise en charge.") }
        return state
    }

    private func savePersonaState(_ state: PersonaState) throws {
        let encoded = try JSONEncoder().encode(state)
        try encoded.write(to: personaFile, options: [.atomic, .completeFileProtection])
        try protect(personaFile)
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
