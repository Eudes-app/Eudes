import CryptoKit
import Darwin
import Foundation

/// Verifies model files without loading multi-gigabyte weights into memory.
struct LocalModelFileStore {
    enum StoreError: Error, Equatable {
        case invalidSize, invalidDigest, changedDuringVerification
    }

    /// Calcule en une seule passe l'empreinte SHA-256 et l'empreinte Git (SHA-1 de
    /// `blob <taille>\0<contenu>`), partagée entre les modèles GGUF et les assets
    /// PocketTTS. Un remplacement ou une réécriture, même à taille identique, change
    /// au moins l'une des deux empreintes.
    static func digests(_ url: URL, size: Int64) throws -> (sha256: String, gitSHA1: String) {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let actual = attributes[.size] as? NSNumber, actual.int64Value == size else {
            throw StoreError.invalidSize
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var sha256 = SHA256()
        var gitSHA1 = Insecure.SHA1()
        gitSHA1.update(data: Data("blob \(size)\0".utf8))
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            sha256.update(data: chunk)
            gitSHA1.update(data: chunk)
        }
        let sha256Digest = sha256.finalize().map { String(format: "%02x", $0) }.joined()
        let gitSHA1Digest = gitSHA1.finalize().map { String(format: "%02x", $0) }.joined()
        return (sha256Digest, gitSHA1Digest)
    }

    static func verify(_ url: URL, size: Int64, sha256: String) throws {
        let actual = try digests(url, size: size)
        guard actual.sha256 == sha256.lowercased() else { throw StoreError.invalidDigest }
    }

    /// Vérifie la taille puis chaque empreinte fournie ; appeler sans aucune
    /// empreinte est une erreur de configuration, jamais un succès.
    static func verify(_ url: URL, size: Int64, sha256: String?, gitSHA1: String?) throws {
        guard sha256 != nil || gitSHA1 != nil else { throw StoreError.invalidDigest }
        let actual = try digests(url, size: size)
        if let sha256, actual.sha256 != sha256.lowercased() { throw StoreError.invalidDigest }
        if let gitSHA1, actual.gitSHA1 != gitSHA1.lowercased() { throw StoreError.invalidDigest }
    }

    /// Cache only an unchanged file within the current process, and across launches
    /// when a store is provided. Replacement, modification, removal or a different
    /// expected digest forces a rehash.
    ///
    /// L'empreinte est liée au fichier par son inode et son `ctime` : un remplacement
    /// change l'inode, une réécriture change le `ctime`, que l'espace utilisateur ne
    /// peut pas antidater. Écrire ce cache demande le même accès au conteneur que
    /// remplacer le modèle, donc il n'ouvre aucune capacité nouvelle.
    struct VerificationCache: Sendable {
        private struct Stamp: Codable, Equatable, Sendable {
            let device: UInt64
            let inode: UInt64
            let size: Int64
            let modified: Date
            let changedSeconds: Int64
            let changedNanoseconds: Int64
        }
        private struct Entry: Codable, Sendable {
            let stamp: Stamp
            let size: Int64
            let sha256: String
            /// Empreinte Git, absente des entrées écrites avant sa mutualisation :
            /// une vérification qui l'attend ne fait pas confiance au cache et re-hache.
            let gitSHA1: String?
        }
        /// Clé = chemin absolu. Le fichier de cache ne contient que des empreintes.
        private var entries: [String: Entry] = [:]
        private let storeURL: URL?
        private var didLoad = false

        init(storeURL: URL? = nil) { self.storeURL = storeURL }

        /// Emplacement partagé entre lancements, à côté des modèles téléchargés.
        static var defaultStoreURL: URL {
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Eudes/model-verification.json")
        }

        private mutating func loadIfNeeded() {
            guard !didLoad else { return }
            didLoad = true
            guard let storeURL, let data = try? Data(contentsOf: storeURL),
                  let stored = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
            entries = stored
        }

        /// Le cache est une optimisation : un échec d'écriture ne doit jamais faire
        /// échouer une vérification. Les entrées dont le fichier a disparu sont retirées.
        private mutating func persist() {
            guard let storeURL else { return }
            entries = entries.filter { FileManager.default.fileExists(atPath: $0.key) }
            guard let data = try? JSONEncoder().encode(entries) else { return }
            try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: storeURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storeURL.path)
        }

        private func stamp(_ url: URL) throws -> Stamp? {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let device = attributes[.systemNumber] as? NSNumber,
                  let inode = attributes[.systemFileNumber] as? NSNumber,
                  let size = attributes[.size] as? NSNumber,
                  let modified = attributes[.modificationDate] as? Date else { return nil }
            var info = stat()
            let result = url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return Int32(-1) }
                return lstat(path, &info)
            }
            guard result == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            return Stamp(device: device.uint64Value, inode: inode.uint64Value,
                         size: size.int64Value, modified: modified,
                         changedSeconds: Int64(info.st_ctimespec.tv_sec),
                         changedNanoseconds: Int64(info.st_ctimespec.tv_nsec))
        }

        /// Renvoie vrai quand l'empreinte enregistrée a été réutilisée sans relire
        /// le fichier : c'est la mesure du gain au lancement. Les deux empreintes
        /// attendues doivent être satisfaites par l'entrée : une entrée ancienne
        /// sans `gitSHA1` ne valide pas une vérification qui en demande une (elle
        /// est re-hachée, puis complétée — migration transparente du cache JSON).
        @discardableResult
        mutating func verify(_ url: URL, size: Int64, sha256: String? = nil, gitSHA1: String? = nil) throws -> Bool {
            try Task.checkCancellation()
            guard sha256 != nil || gitSHA1 != nil else { throw StoreError.invalidDigest }
            loadIfNeeded()
            let key = url.path
            let expectedSHA256 = sha256?.lowercased()
            let expectedGitSHA1 = gitSHA1?.lowercased()
            let before = try stamp(url)
            if let before, let cached = entries[key], cached.stamp == before, cached.size == size,
               (expectedSHA256 == nil || cached.sha256 == expectedSHA256),
               (expectedGitSHA1 == nil || cached.gitSHA1 == expectedGitSHA1) { return true }
            if entries.removeValue(forKey: key) != nil { persist() }
            let actual = try LocalModelFileStore.digests(url, size: size)
            if let expectedSHA256, actual.sha256 != expectedSHA256 { throw StoreError.invalidDigest }
            if let expectedGitSHA1, actual.gitSHA1 != expectedGitSHA1 { throw StoreError.invalidDigest }
            let after = try stamp(url)
            if let before, let after {
                guard before == after else { throw StoreError.changedDuringVerification }
                entries[key] = Entry(stamp: before, size: size, sha256: actual.sha256, gitSHA1: actual.gitSHA1)
                persist()
            }
            return false
        }
    }

    /// The temporary file and destination must be on the same volume. Verification
    /// occurs before replacement, so a corrupt download cannot replace a good model.
    static func installVerified(from temporaryURL: URL, at destination: URL,
                                size: Int64, sha256: String) throws {
        try verify(temporaryURL, size: size, sha256: sha256)
        try Task.checkCancellation()
        let manager = FileManager.default
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: temporaryURL)
        } else {
            try manager.moveItem(at: temporaryURL, to: destination)
        }
        var directory = destination.deletingLastPathComponent()
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
    }
}
