import SwiftUI

/// Point d'entrée unique du rangement automatique (fig. 1 de la maquette, variante PR #68 :
/// la carte sous « Récentes » est retirée, il ne reste que le bouton rond).
/// Famille `RoundButton` (44 pt, contour 0,5) ; point rouge tant que des conversations
/// restent sans dossier et que la fonctionnalité n’a jamais servi.
struct AutoSortEntryButton: View {
    let showRedDot: Bool
    let action: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            RoundButton(symbol: "sparkles", label: "Rangement automatique", action: action)
            if showRedDot {
                Circle()
                    .fill(Palette.warningText)
                    .frame(width: 9, height: 9)
                    .offset(x: 1, y: -1)
                     .accessibilityHidden(true)
            }
        .}
         .accessibilityIdentifier("history.autoSort")
    }
}
