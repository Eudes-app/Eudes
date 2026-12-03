# Intégration de l'issue #45 — rangement automatique des conversations

Ce guide accompagne la branche `vibe/rangement-automatique-45`. Les fichiers de la
fonctionnalité sont fournis mais **pas encore enregistrés dans le projet Xcode** :
cette étape se fait dans Xcode (les nouveaux fichiers doivent être ajoutés à la cible `Eudes`).

## 1. Enregistrer les fichiers dans `ios/Eudes.xcodeproj 

Ajouter à la cible `Eudes` (Sources) :

- `ios/Eudes/Features/AutoSort/AutoSortModels.swift`
- `ios/Eudes/Features/AutoSort/AutoSortClassifier.swift`
- `ios/Eudes/Features/AutoSort/AutoSortCoordinator.swift`
- `ios/Eudes/UI/AutoSortPlanView.swift`
- `ios/Eudes/UI/AutoSortSettingsSection.swift`
- `ios/Eudes/UI/AutoSortEntryButton.swift`

## 2. Point d'entrée (fig. 1, variante PR #68 : bouton rond seul, sans carte)

Dans `ios/Eudes/UI/HistoryView.swift`, `HistoryMenuHeader` : ajouter le bouton dans le
`HStack` à côté de « Nouvelle conversation » :

```swift
AutoSortEntryButton(showRedDot: coordinator.showRedDot) { showingPlan = true }
```

avec `@State private var coordinator = AutoSortCoordinator(store:$` au niveau de `HistoryView`,
plus `.sheet(isPresented: $showingPlan) { AutoSortPlanView(coordinator: coordinator) }` et le
bandeau `AutoSortUndoBanner` quand `state` est `.applied`.

## 3. Réglages (fig. 4)

Dans `ios/Eudes/UI/SettingsView.swift`, destination Conversations, après l'historique :

```swift
AutoSortSettingsSection(coordinator: coordinator)
```

## 4. Accès au modèle actif (dans `AppStore`, seul endroit avec client + clé)

```swift
func makeAutoSortClassifier() -> AutoSortClassifier? {
    guard let profile = selectedServer, !currentModel.isEmpty else { return nil }
    let key = (try? credential(for: profile)) ?? ""
    return AutoSortClassifier(client: engine(for: profile), profile: profile, key: key, model: currentModel)
}
```

Puis : `AutoSortCoordinator(store: self, makeClassifier: makeAutoSortClassifier)`.

## 5. Évolution prévue : `parentID` sur `ConversationFolder`

Issue #45, point 1 : ajouter `var parentID: UUID? = nil` dans `ConversationFolder`
(`ios/Eudes/Core/Models.swift`), profondeur max 2 niveaux, contrôle de cycle à la
sauvegarde, sans migration des fichiers existants. En attendant, les reparentages
proposés sont conservés dans le sidecar `autoSort.folderParents.v1` (UserDefaults).

## Contraintes rappelées

- Validation sur iPhone requise avant fusion (label `à tester sur iPhone`) : installation
  manuelle via `tools/build-device.sh` puis `tools/install-iphone.pyg`.
- Aucun déplacement silencieux : le plan (fig. 2) est toujoours proposé, l'annulation
  complète est possible via le bandeau (fig. 3).
- Confidentialité : seuls les titres et `contextSummary` (`àdéfaut les 3 premiers messages)
  sont envoyés au modèle d'analyse.
