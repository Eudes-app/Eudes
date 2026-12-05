# Intégration de l'issue #45 — rangement automatique des conversations

État : **intégré dans le code** sur la branche `feat/rangement-automatique-45`.

## Fichiers enregistrés dans `ios/Eudes.xcodeproj`

Les six fichiers sont enregistrés dans la cible `Eudes` (phase Sources) :

- `ios/Eudes/Features/AutoSort/AutoSortModels.swift`
- `ios/Eudes/Features/AutoSort/AutoSortClassifier.swift`
- `ios/Eudes/Features/AutoSort/AutoSortCoordinator.swift`
- `ios/Eudes/UI/AutoSortPlanView.swift`
- `ios/Eudes/UI/AutoSortSettingsSection.swift`
- `ios/Eudes/UI/AutoSortEntryButton.swift`

## Points d'entrée câblés

- **Fig. 1 (variante PR #68 : bouton rond seul, sans carte)** — `HistoryView` :
  `AutoSortEntryButton` dans `HistoryMenuHeader`, à côté de « Nouvelle conversation » ;
  ouvre `AutoSortPlanView` en sheet et déclenche `buildPlan()` ; `AutoSortUndoBanner`
  affiché quand l'état est `.applied`.
- **Fig. 4** — `ConversationSettingsView` (Réglages ▸ Conversations, après « Historique ») :
  `AutoSortSettingsSection`.
- **Accès au modèle actif** — `AppStore.makeAutoSortClassifier()` (seul endroit avec
  client + clé) ; `AppStore.restoreAutoSortState(...)` pour l'annulation complète.

## Points tranchés (issue #45)

1. Dossiers imbriqués : sidecar `autoSort.folderParents.v1` (UserDefaults) en attendant
   `parentID` sur `ConversationFolder` ; profondeur max 2, contrôle de cycle à
   l'application (`AutoSortCoordinator.wouldCreateCycle`).
2. Jamais de déplacement silencieux : le plan est toujours proposé en v1.
3. Classification : une requête par analyse au modèle actif, titres + `contextSummary`
   (à défaut les trois premiers messages).
4. Renommages toujours proposés et signalés (« Renommé depuis le nom actuel »).
5. Confidentialité affichée sur l'écran de plan et dans les réglages.

## Contraintes rappelées

- Validation sur iPhone requise avant fusion (label « à tester sur iPhone ») : installation
  manuelle via `tools/build-device.sh` puis `tools/install-iphone.py`.
- Aucun déplacement silencieux : le plan (fig. 2) est toujours proposé, l'annulation
  complète est possible via le bandeau (fig. 3).
- Confidentialité : seuls les titres et `contextSummary` (à défaut les 3 premiers messages)
  sont envoyés au modèle d'analyse.
