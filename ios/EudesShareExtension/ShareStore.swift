import Foundation

/// Zone partagée entre la Share Extension et l'app principale (issue #167).
/// Le contenu est déposé dans l'App Group, protégé (protection de fichiers complète),
/// borné en taille, et purgé après consommation ou expiration (15 minutes).
/// Aucun contenu sensible ne transite par le deep link.
final class ShareStore: @unchecked Sendable {
    static let shared = ShareStore()

    private static let appGroupIdentifier = "group.fr.eudes.app"
    private static let maxContentSize = 1_000_000
    private static let expirationInterval: TimeInterval = 15 * 60

    private struct SharedPayload: Codable {
        var kind: String
        var content: String
        var createdAt: Date
    }

    private var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier)
            .map { $0.appendingPathComponent("share-inbox", isDirectory: true) }
    }

    private var payloadFile: URL? {
        containerURL?.appendingPathComponent("pending.json")
    }

    private init() {}

    func save(text: String) {
        guard text.utf8.count <= Self.maxContentSize else { return }
        save(payload: SharedPayload(kind: "text", content: text, createdAt: Date()))
    }

    func save(url: String) {
        guard url.utf8.count <= Self.maxContentSize else { return }
        save(payload: SharedPayload(kind: "url", content: url, createdAt: Date()))
    }

    private func save(payload: SharedPayload) {
        guard let file = payloadFile else { return }
        let directory = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: file, options: .atomic)
        applyProtection(to: file)
        applyProtection(to: directory)
    }

    func consumePending() -> (kind: String, content: String)? {
        guard let file = payloadFile,
              let data = try? Data(contentsOf: file),
              let payload = try? JSONDecoder().decode(SharedPayload.self, from: data) else {
            return nil
        }
        if Date().timeIntervalSince(payload.createdAt) > Self.expirationInterval {
            purge()
            return nil
        }
        let result = (kind: payload.kind, content: payload.content)
        purge()
        return result
    }

    func purge() {
        guard let file = payloadFile else { return }
        try? FileManager.default.removeItem(at: file)
    }

    private func applyProtection(to url: URL) {
        var resource = url
        try? resource.setResourceValues(URLResourceValues().isExcludedFromBackup(true))
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: resource.path
        )
    }
}
