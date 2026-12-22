# Architecture

Carte du code pour s'orienter vite. Les règles de travail sont dans [AGENTS.md](../AGENTS.md), les parcours de livraison dans [DELIVERY_WORKFLOWS.md](DELIVERY_WORKFLOWS.md).

## Vue d'ensemble

Une app SwiftUI, un état applicatif central, trois moteurs interchangeables derrière le même contrat.

```mermaid
flowchart LR
  UI[SwiftUI · RootView, ChatView] --> Store[AppStore · MainActor]
  Store --> Remote[LocalAPIClient]
  Store --> Apple[AppleModelClient]
  Store --> Local[LocalModelClient]
  Local --> Engine[LocalLlamaEngine · actor]
  Engine --> Llama[EudesLlama · llama.cpp]
  Store --> Storage[PrivateStorage + KeychainStore]
  Store --> Voice[VoiceAssistant]
  Voice --> TTS[PocketTTS · Core ML]
  Store --> Web[WebSearchClient]
```

| Rôle | Protocole | Implémentations |
|---|---|---|
| Générer une réponse | `EudesAPIClient` | `LocalAPIClient` (serveur), `AppleModelClient`, `LocalModelClient` (GGUF) |
| Reprendre une réponse interrompue | `RecoverableResponseClient` | `OpenAIRecoverableResponseClient` |
| Chercher sur le Web | `WebSearching` | `WebSearchClient` |
| Transcrire la voix | `LocalSpeechTranscribing` | transcription Apple (`SpeechAnalyzer`) |
| Lire l'état thermique et la batterie | `DeviceConditionsProviding` | `SystemDeviceConditions` (`ProcessInfo`, `UIDevice`) |

## État applicatif

`AppStore` (`ios/Eudes/App/AppStore.swift`, `@MainActor ObservableObject`) porte tout : profils de serveurs, conversations, brouillons, images et documents joints, état de génération, vérification de connexion, réglages de contexte. Les vues lisent ses propriétés publiées ; les services ne connaissent pas SwiftUI. Les dépendances coûteuses sont injectées à l'initialisation (client HTTP, recherche Web, moteur local, horloge), ce qui rend la suite XCTest déterministe.

## Concurrence

- L'interface et l'état vivent sur le `MainActor` ; les appels longs sont des `Task` annulables.
- Le moteur local est un `actor` (`LocalLlamaEngine`) : un seul chargement à la fois, génération sérialisée, déchargement explicite.
- La progression de génération est diffusée par un callback `@MainActor`, jamais en écrivant l'état depuis un fil de fond.
- La reprise après retour au premier plan repose sur un drapeau **gardé en mémoire** : une app relancée depuis zéro ne reprend pas une génération interrompue.

## Persistance

| Donnée | Emplacement | Protection |
|---|---|---|
| Conversations, profils, réglages, texte extrait des documents | `Application Support/EudesPrivate/workspace.json` | protection de fichiers complète, dossier et fichier exclus des sauvegardes |
| Bibliothèque opt-in : fichiers d'origine, textes extraits et métadonnées | `Application Support/EudesPrivate/DocumentLibrary/` | protection de fichiers complète, dossier, fichiers et métadonnées exclus des sauvegardes |
| Personas, sélection active et liens des conversations avec un persona | `Application Support/EudesPrivate/personas.json` | protection de fichiers complète, dossier et fichier exclus des sauvegardes ; migré depuis `workspace.json` à l'ouverture |
| Clés d'API | trousseau | `synchronizable=false`, `WhenUnlockedThisDeviceOnly` |
| Modèles GGUF | dossier applicatif, hors sauvegarde | vérification SHA-256 à l'installation, cache d'empreintes en mémoire |

`PrivateStorage` centralise les chemins et les écritures du workspace, `DocumentLibraryStore` ceux de la bibliothèque et `KeychainStore` les clés. Une sauvegarde complète prépare les deux fichiers puis les valide par un marqueur de transaction ; au chargement, une transaction interrompue n'est reprise que si son workspace peut être appliqué sans écraser un historique plus récent. Si `personas.json` ne peut pas être publié, l'écriture retombe sur un enregistrement atomique du seul workspace : l'historique, les demandes d'arrêt et le suivi des réponses distantes restent durables, et le statut d'enregistrement remonte à l'AppStore pour ne pas accepter une édition de persona comme enregistrée. Un `personas.json` illisible ou d'une version inconnue est mis en quarantaine sous `personas.corrupt-<identifiant>.json` ou conservé intact sans bloquer l'historique. Si la migration initiale échoue, les champs hérités restent dans le workspace et l'échec remonte à l'AppStore ; la migration est réessayée. Aucun journal de prompts n'est écrit sur disque.

## Réseau

`LocalAPIClient` crée une session éphémère par opération : pas de cache disque, pas de cookies partagés, pas de proxy applicatif. `NoRedirectDelegate` refuse toute redirection. HTTP n'est accepté que vers les plages privées et la boucle locale, avec un consentement par profil ; HTTPS garde la validation système. Le flux SSE est décodé par `SSEDecoder`, avec bornes de taille et remontée des erreurs de flux.

## Moteurs

- **Serveur** : Chat Completions par défaut, Responses en option, avec reprise des réponses interrompues quand le serveur l'expose.
- **Apple** : `LanguageModelSession` sur iOS 26+, outils `web_search` et `web_fetch` déclarés en `@Generable`, résultats réinjectés dans une synthèse séparée.
- **Local** : llama.cpp compilé via `EudesLlama`. `LocalChatTemplate` applique le gabarit du modèle, `LocalReasoningBoundary` sépare le raisonnement du texte affiché. GPU (`n_gpu_layers = 99`) au premier plan, CPU lorsque l'app n'est pas active, CPU sur simulateur. `LocalThermalGuard` évalue l'état thermique, le mode économie d'énergie et la batterie pour le seul moteur GGUF actif : bandeau et réduction de charge en état sérieux ou économie d'énergie, interruption propre en état critique, bascule proposée vers Apple puis un serveur configuré. `AppStore` écoute la source `DeviceConditionsProviding` ; `LocalLlamaEngine.ThermalPolicy` applique la réduction de threads et de longueur de réponse.
- **Catalogue** : `LocalModelCatalog` décrit fichiers, tailles, empreintes SHA-256, licences et modèles refusés (`deniedModels`) ; les gabarits de conversation sont épinglés dans le bundle (`LocalModelTemplates`, `ios/Eudes/Resources/ChatTemplates/`), le gabarit du GGUF n'est pas utilisé pour le prompt. `LocalModelFileStore` télécharge et vérifie (double empreinte SHA-256 + SHA-1 Git en une passe, cache persistant lié à l'inode et au `ctime` : un remplacement même à taille identique est détecté) ; `LocalModelDownloads` suit la progression et l'annulation ; `LocalLlamaEngine` re-vérifie les assets avant de charger les poids. Voir [MODEL_SECURITY.md](MODEL_SECURITY.md) et `tools/model_security.py`.

## Documents

`DocumentImport` (`ios/Eudes/Services/DocumentImport.swift`) lit un PDF avec PDFKit, ou un Markdown, TXT, CSV, JSON ou fichier de code. Par défaut, seul le texte extrait est conservé dans le brouillon. Pour une page PDF sans couche texte, il rastérise la page (au plus 2048 px par côté) et applique localement Apple Vision (`VNRecognizeTextRequest`, français et anglais) avant de retomber sur l'erreur de scan si aucun texte n'est détecté. Les limites sont appliquées à la lecture : 20 Mo pour un PDF, 2 Mo pour un texte, 200 pages, 32 Ko de texte par document et 64 Ko au total. Un PDF verrouillé est refusé.

`DocumentLibraryStore` (`ios/Eudes/Services/DocumentLibraryStore.swift`) ne conserve le fichier d'origine et son texte qu'après une action explicite d'import ou « Garder dans la bibliothèque ». Il applique une limite de 200 Mo au total, permet le renommage, l'aperçu et la suppression par document, et propose une expiration de 1 à 365 jours désactivée par défaut. Les fichiers et `documents.json` sont en protection complète et exclus des sauvegardes ; les documents expirés sont purgés au chargement de la bibliothèque. La suppression ne modifie pas les conversations.

`ChatMessage.modelText` insère chaque document comme un bloc délimité après le texte de l'utilisateur. Les trois moteurs utilisent ce même texte : Chat Completions, Responses, Apple et les GGUF. Aucune capacité vision ou PDF natif n'est requise. Même lorsqu'il est conservé dans la bibliothèque, le fichier d'origine n'est jamais transmis ; la feuille « Texte extrait » montre le texte envoyé.

## Export sélectif

`ConversationExportRenderer` (`ios/Eudes/Services/ConversationExport.swift`) ne reçoit que la conversation à exporter et des options explicites. Il construit des objets JSON dédiés au lieu de sérialiser les modèles de persistance : les profils, clés, URL de connexion, références distantes, résumés internes, images et autres conversations sont exclus. Le Markdown place les contenus dans des blocs indentés pour empêcher leur interprétation comme balises, liens ou sections.

`ConversationExportView` présente les options et le partage via `ShareLink`. `ConversationExportFileStore` écrit le fichier temporaire avec protection complète, l'exclut des sauvegardes, le supprime à la fermeture de la feuille et purge les fichiers de plus de 15 minutes. Une conversation éphémère affiche un avertissement de copie persistante dans la feuille et dans l'export.

## Voix

Transcription Apple locale, génération par le moteur sélectionné, lecture par les voix système ou PocketTTS en Core ML. `BackgroundVoiceSession` maintient la session hors premier plan avec `VoiceActivityController` et une Live Activity du widget ; `SiriAssistant` et `VoiceActions` exposent les App Intents « Poser une question à Eudes » et « Ouvrir l'assistant vocal Eudes ». Détails : [SIRI.md](SIRI.md), [VOICE_ACTIONS.md](VOICE_ACTIONS.md), [POCKETTTS_COREML.md](POCKETTTS_COREML.md).

## Recherche Web

`WebSearchClient` collecte des sources, `WebSearchContext` les résume sous un budget d'octets pour les tours suivants : le texte intégral ne sert qu'au tour courant. Pour le modèle Apple, la recherche passe par les outils natifs. Détails : [WEB_SEARCH.md](WEB_SEARCH.md), [APPLE_TOOLS.md](APPLE_TOOLS.md).

## Tests

`ios/EudesTests` couvre l'endpoint et les URL, le SSE, le stockage privé, le trousseau, l'extraction des documents, les exports sélectifs, la voix et l'audio d'arrière-plan, PocketTTS, Siri et les parcours Apple. Les services sont remplacés par des fixtures via les protocoles, jamais par des appels réseau réels. Les scripts Python de `tools/` ont leurs propres tests dans `tests/`, exécutés par `automation-checks.yml`.

## Scripts de livraison

| Script | Rôle |
|---|---|
| `tools/test-ios.sh` | suite XCTest sur simulateur |
| `tools/build-device.sh` | compilation Release pour un appareil connecté |
| `tools/install-iphone.py` | installation sur l'appareil détecté |
| `tools/package_ipa.py` | vérification des numéros et IPA non signée |
| `tools/delivery_version.py` | réservation des numéros de version |

## Où lire quoi

- Comportement produit et installation : [README](../README.md)
- Parcours de livraison : [DELIVERY_WORKFLOWS.md](DELIVERY_WORKFLOWS.md)
- Numéros de version : [IPA_VERSIONING.md](IPA_VERSIONING.md)
- Protocoles serveur : [PROTOCOLS.md](PROTOCOLS.md)
- Contexte et génération : [CONTEXT.md](CONTEXT.md)
- Rendu du texte : [RICH_MARKDOWN.md](RICH_MARKDOWN.md), orthographe : [SPELLCHECK.md](SPELLCHECK.md)
