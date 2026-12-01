import Foundation
import PDFKit
import UniformTypeIdentifiers

/// Reads a user-chosen document once and returns its bounded text.
/// The original bytes never enter the workspace and are never sent.
enum DocumentImport {
    static let maxPDFBytes = 20 * 1024 * 1024
    static let maxTextBytes = 2 * 1024 * 1024
    static let maxPages = 200

    /// `UTType.markdown` requires iOS 27; resolve the public identifier on the deployment target.
    private static let markdownType = UTType(filenameExtension: "md")
        ?? UTType(importedAs: "net.daringfireball.markdown")

    /// The Files picker shows these types; validation below still checks the real type.
    static let allowedContentTypes: [UTType] = [
        .pdf, markdownType, .plainText, .commaSeparatedText, .json, .sourceCode
    ]

    static func load(_ url: URL) async throws -> DocumentAttachment {
        try await Task.detached(priority: .userInitiated) {
            try loadSync(url)
        }.value
    }

    static func loadSync(_ url: URL) throws -> DocumentAttachment {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentTypeKey])
        } catch {
            throw DocumentAttachmentError.unreadable
        }
        guard values.isRegularFile == true else { throw DocumentAttachmentError.unreadable }
        let type = values.contentType ?? UTType(filenameExtension: url.pathExtension)
        guard let kind = documentKind(for: type) else { throw DocumentAttachmentError.unsupported }
        let limit = kind == .pdf ? maxPDFBytes : maxTextBytes
        if let size = values.fileSize, size > limit { throw DocumentAttachmentError.tooLarge }

        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw DocumentAttachmentError.unreadable
        }
        let name = displayName(url)

        if kind == .pdf {
            guard data.count <= maxPDFBytes else { throw DocumentAttachmentError.tooLarge }
            return try pdfAttachment(data: data, name: name)
        }

        guard data.count <= maxTextBytes else { throw DocumentAttachmentError.tooLarge }
        let decoded = try decode(data)
        let text = normalized(decoded).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw DocumentAttachmentError.unreadable }
        return try attachment(name: name, kind: kind, pageCount: nil,
                              sourceBytes: data.count, text: text)
    }

    // MARK: - PDF

    private static func pdfAttachment(data: Data, name: String) throws -> DocumentAttachment {
        guard let document = PDFDocument(data: data) else { throw DocumentAttachmentError.unreadable }
        guard !document.isLocked else { throw DocumentAttachmentError.locked }
        guard document.pageCount > 0 else { throw DocumentAttachmentError.unreadable }
        guard document.pageCount <= maxPages else { throw DocumentAttachmentError.tooManyPages }

        var pages: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let value = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !value.isEmpty else { continue }
            pages.append("--- page \(index + 1) ---\n\(value)")
        }
        guard !pages.isEmpty else { throw DocumentAttachmentError.scanned }
        return try attachment(name: name, kind: .pdf, pageCount: document.pageCount,
                              sourceBytes: data.count, text: pages.joined(separator: "\n\n"))
    }

    // MARK: - Text

    private static func decode(_ data: Data) throws -> String {
        guard !data.isEmpty else { throw DocumentAttachmentError.unreadable }
        if let value = String(data: data, encoding: .utf8) { return value }
        // A truncated UTF-16 read can yield an empty string instead of nil, which would be
        // reported as "corrupted" rather than "unsupported encoding".
        if data.count.isMultiple(of: 2),
           let value = String(data: data, encoding: .utf16),
           !value.isEmpty {
            return value
        }
        throw DocumentAttachmentError.encoding
    }

    /// CRLF first, then drop control characters that would corrupt a prompt.
    private static func normalized(_ text: String) -> String {
        var unified = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if unified.hasPrefix("\u{FEFF}") { unified.removeFirst() }
        var value = ""
        value.reserveCapacity(unified.count)
        for scalar in unified.unicodeScalars
        where scalar == "\n" || scalar == "\t" || !CharacterSet.controlCharacters.contains(scalar) {
            value.unicodeScalars.append(scalar)
        }
        return value
    }

    private static func attachment(name: String, kind: DocumentKind, pageCount: Int?,
                                   sourceBytes: Int, text: String) throws -> DocumentAttachment {
        guard text.utf8.count <= DocumentAttachment.maxTextBytes else {
            throw DocumentAttachmentError.tooLong
        }
        return DocumentAttachment(name: name, kind: kind, pageCount: pageCount,
                                  sourceBytes: sourceBytes, text: text)
    }

    // MARK: - Types and names

    private static func documentKind(for type: UTType?) -> DocumentKind? {
        guard let type else { return nil }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: markdownType) { return .markdown }
        if type.conforms(to: .commaSeparatedText) { return .csv }
        if type.conforms(to: .json) { return .json }
        if type.conforms(to: .sourceCode) { return .source }
        if type.conforms(to: .plainText) { return .text }
        return nil
    }

    private static func displayName(_ url: URL) -> String {
        var value = ""
        for scalar in url.lastPathComponent.unicodeScalars
        where scalar != "\n" && scalar != "\t" && !CharacterSet.controlCharacters.contains(scalar) {
            value.unicodeScalars.append(scalar)
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let capped = String(trimmed.prefix(120))
        return capped.isEmpty ? "Document" : capped
    }
}
