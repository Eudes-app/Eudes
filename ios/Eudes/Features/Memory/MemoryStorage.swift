import Foundation

/// Stockage privé de la mémoire long terme dans `EudesPrivate/memory.json`.
/// Même garanties que `personas.json` : protection complète, exclu des sauvegardes, écriture atomique.
final class MemoryStorage {
    private let directory: URL
    private var file: URL { directory.appendingPathComponent("memory.json") }
    private var stagingFile: URL { directory.appendingPathComponent(".memory.json.next") }
    private var backupFile: URL { directory.appendingPathComponent(".memory.json.prev") }

    init(directory: URL? = nil) throws {
        self.directory = try directory ?? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("EudesPrivate", isDirectory: true)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        try protect(self.directory)
    }

    /// Charge l'état de la mémoire, ou un état neuf si le fichier n'existe pas.
    func load() -> MemoryState {
        guard FileManager.default.fileExists(atPath: file.path) else { return MemoryState() }
        do {
            try protect(file)
            let data = try Data(contentsOf: file)
            let state = try JSONDecoder().decode(MemoryState.self, from: data)
            return state
        } catch {
            // Fichier illisible ou corrompu : on repart d'un état neuf sans supprimer le fichier.
            return MemoryState()
        }
    }

    /// Sauvegarde atomique avec protection complète et backup de l'ancienne version.
    @discardableResult
    func save(_ state: MemoryState) throws -> Bool {
        let data = try JSONEncoder().encode(state)
        let hadPrevious = FileManager.default.fileExists(atPath: file.path)
        if hadPrevious {
            let oldData = try Data(contentsOf: file)
            try writeProtected(oldData, to: backupFile)
        }
        do {
            try writeProtected(data, to: stagingFile)
            try writeProtected(data, to: file)
            try? FileManager.default.removeItem(at: stagingFile)
            return true
        } catch {
            // En cas d'échec, restaure le backup si disponible.
            if hadPrevious, FileManager.default.fileExists(atPath: backupFile.path) {
                let oldData = try? Data(contentsOf: backupFile)
                try? oldData?.write(to: file, options: [.atomic, .completeFileProtection])
            }
            try? FileManager.default.removeItem(at: stagingFile)
            throw error
        }
    }

    /// Supprime le fichier de mémoire (utilisé si l'utilisateur efface tout).
    func deleteAll() throws {
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: stagingFile)
        try? FileManager.default.removeItem(at: backupFile)
    }

    private func writeProtected(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        try protect(url)
    }

    private func protect(_ value: URL) throws {
        var url = value
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }
}
