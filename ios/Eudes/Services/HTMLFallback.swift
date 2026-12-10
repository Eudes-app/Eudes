import Foundation
import SwiftUI

/// Amélioration du repli quand NativeHTML.parse renvoie nil (issue #106).
/// Deux mécanismes :
/// 1. HTMLTableConverter : convertit un tableau HTML simple en tableau Markdown
///    (que l'app sait déjà rendre nativement avec défilement horizontal).
/// 2. RawCodeBlock : affiche le texte brut dans un bloc de code clairement démarqué
///    au lieu de texte inline illisible.
enum HTMLFallback {

    /// Convertit les tableaux HTML simples du texte en tableaux Markdown.
    /// Retourne le texte transformé, ou nil si aucun tableau valide trouvé.
    /// Sécurité : aucun script, aucun attribut dangereux — on ne garde que le texte des cellules.
    static func convertTablesToMarkdown(_ source: String) -> String? {
        guard let tableRange = source.range(of: "<table", options: .caseInsensitive),
              let closeRange = source.range(of: "</table>", options: .caseInsensitive) else {
            return nil
        }
        let tableHTML = String(source[tableRange.lowerBound..<closeRange.upperBound])
        guard let markdownTable = parseHTMLTable(tableHTML) else { return nil }
        var result = source
        result.replaceSubrange(tableRange.lowerBound..<closeRange.upperBound, with: markdownTable)
        return result
    }

    /// Parse un fragment <table>…</table> bien formé et produit un tableau Markdown.
    /// Accepte uniquement : table, thead, tbody, tr, th, td — aucun attribut, aucun script.
    static func parseHTMLTable(_ html: String) -> String? {
        // Extraction des lignes <tr>…</tr>
        let rows = extractTags("tr", in: html)
        guard !rows.isEmpty else { return nil }
        var markdownRows: [String] = []
        var isFirstRow = true
        for row in rows {
            let cells = extractTags("th", in: row).isEmpty ? extractTags("td", in: row) : extractTags("th", in: row)
            guard !cells.isEmpty else { continue }
            let cleaned = cells.map { stripTags($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let line = "| " + cleaned.joined(separator: " | ") + " |"
            markdownRows.append(line)
            if isFirstRow {
                // Ligne de séparation Markdown après l'en-tête
                let separator = "|" + cleaned.map { _ in " --- " }.joined(separator: "|") + "|"
                markdownRows.append(separator)
                isFirstRow = false
            }
        }
        guard markdownRows.count >= 2 else { return nil }
        return markdownRows.joined(separator: "\n")
    }

    /// Extrait le contenu des balises d'un type donné (insensible à la casse).
    private static func extractTags(_ tag: String, in html: String) -> [String] {
        var results: [String] = []
        var searchRange = html.startIndex..<html.endIndex
        let openTag = "<\(tag)"
        let closeTag = "</\(tag)>"
        while let openRange = html.range(of: openTag, options: .caseInsensitive, range: searchRange) {
            // Avancer après la balise ouvrante (gérer les attributs éventuels avec >)
            guard let gt = html.range(of: ">", range: openRange.upperBound..<html.endIndex) else { break }
            let contentStart = gt.upperBound
            guard let closeRange = html.range(of: closeTag, options: .caseInsensitive, range: contentStart..<html.endIndex) else { break }
            results.append(String(html[contentStart..<closeRange.lowerBound]))
            searchRange = closeRange.upperBound..<html.endIndex
        }
        return results
    }

    /// Supprime toutes les balises HTML restantes d'un fragment (sécurité : on ne garde que le texte).
    private static func stripTags(_ html: String) -> String {
        var result = html
        while let range = result.range(of: "<[^>]+>", options: .regularExpression) {
            result.replaceSubrange(range, with: "")
        }
        // Décoder les entités HTML courantes
        result = result.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        return result
    }
}

/// Vue SwiftUI pour le repli amélioré : bloc de code démarqué quand le HTML n'est pas reconnu.
struct RawCodeBlock: View {
    let source: String

    var body: some View {
        Text(source)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(Palette.ink)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Palette.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Palette.cornerRadius)
                    .stroke(Palette.border, lineWidth: Palette.separatorWidth)
            )
            .textSelection(.enabled)
    }
}
