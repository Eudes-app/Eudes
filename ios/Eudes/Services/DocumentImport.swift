import CoreGraphics
import Foundation
import PDFKit
import UniformTypeIdentifiers
import Vision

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

    struct Original: Sendable {
        let data: Data
        let fileExtension: String
    }

    struct ImportedDocument: Sendable {
        let attachment: DocumentAttachment
        let original: Original
    }

    static func load(_ url: URL) async throws -> DocumentAttachment {
        try await Task.detached(priority: .userInitiated) {
            try loadSyncPreservingOriginal(url).attachment
        }.value
    }

    static func loadPreservingOriginal(_ url: URL) async throws -> ImportedDocument {
        try await Task.detached(priority: .userInitiated) {
            try loadSyncPreservingOriginal(url)
        }.value
    }

    static func loadSync(_ url: URL) throws -> DocumentAttachment {
        try loadSyncPreservingOriginal(url).attachment
    }

    static func loadSyncPreservingOriginal(_ url: URL) throws -> ImportedDocument {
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
        let original = Original(data: data, fileExtension: url.pathExtension)

        if kind == .pdf {
            guard data.count <= maxPDFBytes else { throw DocumentAttachmentError.tooLarge }
            return ImportedDocument(attachment: try pdfAttachment(data: data, name: name), original: original)
        }

        guard data.count <= maxTextBytes else { throw DocumentAttachmentError.tooLarge }
        let decoded = try decode(data)
        let text = normalized(decoded).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw DocumentAttachmentError.unreadable }
        return ImportedDocument(
            attachment: try attachment(name: name, kind: kind, pageCount: nil,
                                       sourceBytes: data.count, text: text),
            original: original
        )
    }

    // MARK: - PDF

    private static let maxOCRDimension = 2048

    private static func pdfAttachment(data: Data, name: String) throws -> DocumentAttachment {
        guard let document = PDFDocument(data: data) else { throw DocumentAttachmentError.unreadable }
        guard !document.isLocked else { throw DocumentAttachmentError.locked }
        guard document.pageCount > 0 else { throw DocumentAttachmentError.unreadable }
        guard document.pageCount <= maxPages else { throw DocumentAttachmentError.tooManyPages }

        var pages: [String] = []
        var totalBytes = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            var value = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if value.isEmpty {
                value = ocrText(for: page)
            }
            guard !value.isEmpty else { continue }
            let entry = "--- page \(index + 1) ---\n\(value)"
            totalBytes += entry.utf8.count + (pages.isEmpty ? 0 : 2)
            guard totalBytes <= DocumentAttachment.maxTextBytes else { throw DocumentAttachmentError.tooLong }
            pages.append(entry)
        }
        guard !pages.isEmpty else { throw DocumentAttachmentError.scanned }
        return try attachment(name: name, kind: .pdf, pageCount: document.pageCount,
                              sourceBytes: data.count, text: pages.joined(separator: "\n\n"))
    }

    /// Local fallback for pages without a text layer. The raster is bounded to
    /// `maxOCRDimension` pixels per side (at most ~16 MB RGBA) and released after
    /// each page; PDFKit text still takes priority whenever it exists.
    private static func ocrText(for page: PDFPage) -> String {
        autoreleasepool { () -> String in
            guard let pageRef = page.pageRef else { return "" }
            let box = pageRef.getBoxRect(.cropBox)
            let longestSide = max(box.width, box.height)
            guard longestSide > 0 else { return "" }
            let quarterTurn = pageRef.rotationAngle % 180 != 0
            let scale = min(4, CGFloat(maxOCRDimension) / longestSide)
            let drawnWidth = quarterTurn ? box.height : box.width
            let drawnHeight = quarterTurn ? box.width : box.height
            let width = max(1, Int((drawnWidth * scale).rounded(.up)))
            let height = max(1, Int((drawnHeight * scale).rounded(.up)))
            guard let context = CGContext(data: nil, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return ""
            }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let target = CGRect(x: 0, y: 0, width: width, height: height)
            context.concatenate(pageRef.getDrawingTransform(.cropBox, rect: target, rotate: 0,
                                                             preserveAspectRatio: true))
            context.clip(to: box)
            context.drawPDFPage(pageRef)
            guard let image = context.makeImage() else { return "" }

            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["fr-FR", "en-US"]
            let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
            do {
                try handler.perform([request])
            } catch {
                return ""
            }
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return normalized(lines.joined(separator: "\n"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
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
