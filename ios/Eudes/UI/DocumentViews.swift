import Foundation
import SwiftUI

enum DocumentPresentation {
    static func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }

    static func shortMeta(_ document: DocumentAttachment) -> String {
        var parts: [String] = []
        if let pages = document.pageCount { parts.append("\(pages) pages") }
        parts.append(bytes(document.textBytes) + " extraits")
        return parts.joined(separator: " · ")
    }

    static func meta(_ document: DocumentAttachment) -> String {
        var parts: [String] = [document.kind.title]
        if let pages = document.pageCount { parts.append("\(pages) pages") }
        parts.append(bytes(document.textBytes) + " extraits")
        if let source = document.sourceBytes { parts.append(bytes(source)) }
        return parts.joined(separator: " · ")
    }
}

struct DocumentKindBadge: View {
    let kind: DocumentKind
    var size: CGFloat = 36

    var body: some View {
        Text(kind.badge)
            .font(.system(size: size * 0.25, weight: .bold))
            .minimumScaleFactor(0.7)
            .lineLimit(1)
            .foregroundStyle(Palette.background)
            .frame(width: size, height: size)
            .background(Palette.ink, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct DraftDocumentChip: View {
    let document: DocumentAttachment
    var onOpen: () -> Void
    var onRemove: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                DocumentKindBadge(kind: document.kind, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(document.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(DocumentPresentation.shortMeta(document))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 22)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(width: 214, height: 62, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Palette.border, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ouvrir le texte extrait de \(document.name)")
        .overlay(alignment: .topTrailing) {
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Palette.background))
                    .overlay(Circle().strokeBorder(Palette.border, lineWidth: 0.5))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Retirer ce document du brouillon")
            .accessibilityIdentifier("document.remove")
            .offset(x: 7, y: -7)
        }
        .frame(width: 214, height: 62)
    }
}

struct DocumentMessageRow: View {
    let document: DocumentAttachment
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 9) {
                DocumentKindBadge(kind: document.kind, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(document.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(DocumentPresentation.shortMeta(document))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Palette.border, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ouvrir le texte extrait de \(document.name)")
    }
}

/// The saved text is the only copy of the document; show exactly what the model received.
struct DocumentTextSheet: View {
    let document: DocumentAttachment
    var onRemove: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        DocumentKindBadge(kind: document.kind, size: 40)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(document.name)
                                .font(.headline)
                                .lineLimit(2)
                            Text(DocumentPresentation.meta(document))
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                    }

                    Label("Extrait sur cet iPhone. Le fichier d’origine n’est pas conservé et rien n’est envoyé avant le message.",
                          systemImage: "lock")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Palette.cornerRadius))

                    Text(document.text)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Palette.cornerRadius))

                    if let onRemove {
                        Button(role: .destructive) {
                            onRemove()
                            dismiss()
                        } label: {
                            Text("Retirer du brouillon")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("document.removeFromDraft")
                    }
                }
                .padding(18)
            }
            .navigationTitle("Texte extrait")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
