# Eudes — tes LLM, sur ton iPhone, rien que pour toi

Client iOS natif et gratuit pour discuter avec **tes propres modèles** : ton serveur local
(vLLM, llama.cpp, LM Studio, Ollama…), le modèle Apple embarqué (iOS 26+), ou un modèle GGUF
téléchargé et exécuté directement sur l'iPhone.

**Aucun compte, aucune analytics, aucun serveur de l'éditeur** : tes conversations et tes
réglages restent sur l'appareil.

<div align="center">
  <b>Conversation</b><br>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/conversation-sombre-107.png">
    <img src="docs/screenshots/conversation-clair-107.png" alt="Conversation avec Eudes" width="680">
  </picture>
</div>

## Pourquoi l'utiliser ?

- **Chat en streaming** : Markdown, blocs de code, images et documents (PDF, texte, code source)
- **Trois moteurs au choix** : serveur compatible OpenAI, modèle Apple on-device, GGUF local accéléré en Metal
- **Assistant vocal** : transcription et lecture 100 % locales, Live Activity, Siri et Raccourcis
- **Recherche Web optionnelle**, activée d'un appui depuis le composeur
- **Historique et dossiers sur l'appareil**, modèle mémorisé avec chaque conversation
- **Français natif**, clair ou sombre, iPhone et iPad (iOS 17 minimum)

<div align="center">
  <b>Assistant vocal</b><br>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/voix-sombre-107.png">
    <img src="docs/screenshots/voix-clair-107.png" alt="Assistant vocal" width="680">
  </picture>
</div>

<div align="center">
  <b>Serveur local</b><br>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/serveur-sombre-107.png">
    <img src="docs/screenshots/serveur-clair-107.png" alt="Configuration d'un serveur local" width="680">
  </picture>
</div>

<div align="center">
  <b>Historique et dossiers</b><br>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/historique-sombre-107.png">
    <img src="docs/screenshots/historique-clair-107.png" alt="Historique et dossiers" width="680">
  </picture>
</div>

<div align="center">
  <b>Réglages</b><br>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/reglages-sombre-107.png">
    <img src="docs/screenshots/reglages-clair-107.png" alt="Réglages Eudes" width="680">
  </picture>
</div>

*Aperçu en thème clair ou sombre selon l'apparence GitHub (données de démonstration). Toutes les
captures sont dans [la galerie](docs/GALLERY.md).*

## Ta vie privée d'abord

Historique protégé par la protection de fichiers iOS et exclu des sauvegardes, clés API dans le
trousseau sans synchronisation, aucune connexion au démarrage, redirections refusées, aucune
télémétrie. HTTP autorisé en local, avec ton consentement explicite par profil.

## Installer sans Mac

Aucune version signée n'est publiée : l'IPA se compile sur GitHub Actions et se signe avec **ton
identifiant Apple gratuit**.

1. Onglet **Actions** du dépôt → workflow **Build IPA** → **Run workflow** → télécharge l'artefact `.ipa` non signé.
2. Signe-le avec **Sideloadly** (PC ou Mac) ou **SideStore** (directement sur l'iPhone), puis installe.
3. Garde l'identifiant de bundle `fr.eudes.app` pour les mises à jour.

Avec un compte gratuit, la signature dure 7 jours : SideStore la renouvelle sans câble.

## Compiler soi-même

Clone le dépôt, ouvre `ios/Eudes.xcodeproj` dans **Xcode 27 ou ultérieur**, lance le scheme **Eudes**
sur simulateur ou sur ton iPhone (ta Team dans Signing & Capabilities). Tests : `bash tools/test-ios.sh`.

## Liens utiles

- [Galerie de captures](docs/GALLERY.md) · [Architecture](docs/ARCHITECTURE.md) · [Parcours de livraison](docs/DELIVERY_WORKFLOWS.md) · [Changelog](CHANGELOG.md)
- [Contribuer](CONTRIBUTING.md) · [Signaler un problème](https://github.com/Eudes-app/Eudes/issues/new/choose) · [Sécurité](SECURITY.md)
- Licence **GNU GPL v3** avec permission supplémentaire pour les magasins d'applications : [LICENSE](LICENSE), [LICENSE-EXCEPTIONS.md](LICENSE-EXCEPTIONS.md)

*État : application en développement — version 1.111 (build 113), distribuée hors App Store par
sideloading. Résultats CI dans [Actions](https://github.com/Eudes-app/Eudes/actions).*

## Instructions pour les assistants IA

Lire [AGENTS.md](AGENTS.md), puis le [skill de suivi Eudes](.agents/skills/eudes-development-cycle/SKILL.md)
avant de modifier le dépôt ou d'en rapporter l'avancement. Cette version du skill est la référence
pour le checkout courant ; elle décrit l'affichage des étapes, tandis que GitHub Actions gère
les automatismes. Un outil qui ne charge pas `AGENTS.md` automatiquement doit être configuré
pour le lire explicitement. La présence des fichiers ne garantit pas leur lecture par tous les outils.

Ce dépôt est public : **aucun nom, prénom, adresse, adresse e-mail, identifiant d'appareil, adresse
réseau privée réelle, jeton ou clé ne doit être écrit** dans le code, les documents, les commits,
les issues, les pull requests, les commentaires de revue, les captures ou les artefacts. Les règles
et les formulations neutres attendues sont dans [AGENTS.md](AGENTS.md#never-publish-personal-data).
La règle est aussi outillée : un hook `pre-commit` refuse le commit qui introduit une telle valeur,
et le workflow `Personal data check` contrôle le texte des issues et des pull requests. Mise en
place du hook et valeurs d'exemple admises : [CONTRIBUTING.md](CONTRIBUTING.md#garde-fou-automatique).

## Structure du dépôt

Tout le code est dans [ios/](ios/). Ouvrir `ios/Eudes.xcodeproj`, pas un fichier Swift isolé.

| Chemin | Contenu |
|---|---|
| `ios/Eudes/App` | point d'entrée et état applicatif |
| `ios/Eudes/Core` | modèles, URLs et endpoints locaux, décodeur SSE |
| `ios/Eudes/Services` | réseau, stockage privé, trousseau, moteur llama.cpp, PocketTTS, Siri, recherche Web |
| `ios/Eudes/UI` | vues SwiftUI et design system |
| `ios/Eudes/Shared` | App Intents et attributs d'activité partagés avec le widget |
| `ios/EudesTests` | suite XCTest |
| `ios/EudesVoiceWidget` | widget et Live Activity de l'assistant vocal |
| `ios/Packages/EudesLlama` | paquet local autour de llama.cpp, épinglé à une révision |
| `tools/`, `tests/` | scripts de développement et tests Python, jamais embarqués dans l'app |

`ios/Version.xcconfig` porte la version de base ; les numéros de livraison sont réservés dans le registre GitHub commun, selon la [procédure de versionnement des IPA](docs/IPA_VERSIONING.md). La carte du code, les protocoles internes et les flux sont décrits dans [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Les trois moteurs

1. **Serveur compatible OpenAI** — Chat Completions par défaut, Responses en option, protocole choisi par connexion. Les domaines de fournisseurs sont autorisés avec validation TLS et refus des redirections ; la boucle locale (`localhost`, `127.0.0.1`, `[::1]`) est acceptée. Voir [protocoles et limites](docs/PROTOCOLS.md) et [boucle locale](docs/LOCALHOST.md).
2. **Modèle Apple** — `SystemLanguageModel` sur iOS 26+ avec Apple Intelligence activé. Aucune clé ni requête distante pour le modèle ; la recherche Web passe par les outils natifs `web_search` et `web_fetch`, décrits dans [outils natifs du modèle Apple](docs/APPLE_TOOLS.md).
3. **Modèles GGUF sur l'iPhone** — llama.cpp compilé dans l'app, catalogue de modèles à licence compatible distribution : LFM3 1.7B et VL 2B, Qwen3.5 0,8B, 2B et 4B, Gemma 4 E2B et E4B, Bonsai 2B et 4B (vision), Granite 4.2 3B, Phi-4-mini, Ministral 3 3B (vision). Les fichiers sont téléchargés depuis Hugging Face à la demande à une révision épinglée, re-vérifiés par empreinte (SHA-256, ou SHA-1 Git pour PocketTTS) avant chaque chargement — un remplacement même à taille identique est détecté — puis exécutés en Metal au premier plan et en CPU lorsque l'app n'est plus active. Les gabarits de conversation sont épinglés dans le bundle, jamais lus du GGUF pour construire le prompt. La fenêtre de contexte est calculée par modèle à partir de la mémoire réellement disponible, voir [contexte et longueur de réponse](docs/CONTEXT.md). Voir [sécurité des modèles locaux](docs/MODEL_SECURITY.md). Un garde-fou thermique et batterie ralentit la génération locale quand l'iPhone chauffe ou passe en mode économie d'énergie, signale une batterie faible, l'arrête en état critique et propose de basculer vers le modèle Apple ou un serveur configuré.

## Ce que fait Eudes

- Chat en streaming, Markdown et blocs de code, arrêt et régénération ; les réponses partielles ne sont pas réinjectées dans le contexte.
- Images en entrée avec les modèles vision (`LFM3 VL 2B`, `Bonsai 2B` et `4B`, `Ministral 3 3B`) : photothèque ou presse-papiers, avec avertissement si le modèle choisi est purement textuel.
- Documents en entrée : PDF (y compris les PDF numérisés grâce à une reconnaissance de texte locale en repli lorsque la couche texte est absente), Markdown, TXT, CSV, JSON et code source. Le texte est extrait sur l'appareil, borné puis joint comme données. Par défaut, le fichier d'origine n'est ni conservé ni envoyé. Une bibliothèque optionnelle dans Réglages permet de conserver explicitement chaque document et son texte dans un espace privé exclu des sauvegardes, puis de les réutiliser dans plusieurs conversations ; seul le texte extrait est transmis, jamais le fichier d'origine. Fonctionne avec tous les modèles texte, y compris Apple et les GGUF ; pas de DOCX/XLSX.
- Plusieurs profils de serveurs, clé API facultative dans le trousseau, découverte via `/models`, identifiants proposés depuis le catalogue public NVIDIA Build, ou identifiant de modèle saisi à la main si la découverte n'est pas disponible.
- Historique, recherche et suppression des conversations sur l'appareil ; le modèle est mémorisé avec chaque conversation.
- Instruction système, température, limite de tokens et fenêtre de contexte réglables.
- Vérification orthographique native dans le champ de message, sur l'appareil, désactivable ; voir [orthographe](docs/SPELLCHECK.md).
- Assistant vocal : transcription Apple locale (`SpeechAnalyzer`, iOS 26+), lecture par les voix système ou par PocketTTS en Core ML, Live Activity et poursuite de la session en arrière-plan ; voir [actions vocales](docs/VOICE_ACTIONS.md).
- Siri et Raccourcis : poser une question sans ouvrir l'app, ou lancer l'assistant vocal ; voir [Siri et Raccourcis](docs/SIRI.md).
- Recherche Web expérimentale, réglable séparément pour le chat et la voix, autorisée par le bouton globe du composeur ; voir [recherche Web](docs/WEB_SEARCH.md).
- Copie explicite, presse-papiers local uniquement, expiration après deux minutes.
- Export sélectif d'une conversation en Markdown ou JSON, avec options pour le raisonnement, les documents, les sources Web et les métadonnées des moteurs. Le partage passe par une action explicite ; les images, les réglages de connexion et les autres conversations sont exclus. Un export depuis le mode éphémère avertit qu'il crée une copie persistante.
- Protection des données à l'écran lorsque l'app devient inactive.

## Captures

[La galerie](docs/GALLERY.md) rassemble les captures de l'application (thèmes clair et sombre), ajoutées au fil des pull requests qui touchent un écran. Son tableau de couverture indique les écrans déjà documentés et ceux qui n'ont pas encore d'image ; toutes les captures utilisent des données de démonstration, sans conversation personnelle, sans adresse réseau réelle et sans clé.

## Installer sans Mac

Aucune version signée n'est publiée : l'app se compile sur GitHub Actions et se signe avec ton propre identifiant Apple.

1. Onglet **Actions** du dépôt, workflow **Build IPA**, puis **Run workflow** sur la branche voulue (un tag `v*` le déclenche aussi). Le run réserve une paire version/build et produit une **IPA non signée**, publiée comme artefact `eudes-<version>-build-<n>-unsigned-…`.
2. Télécharger et décompresser l'artefact, puis signer le `.ipa` avec un identifiant Apple gratuit : **Sideloadly** sur PC ou Mac, ou **SideStore** sur l'iPhone.
3. Installer sur l'appareil. Un compte gratuit impose une signature valable 7 jours : SideStore la renouvelle sans câble, Sideloadly demande de rebrancher.
4. Garder l'identifiant de bundle `fr.eudes.app` pour les mises à jour : en changer supprime l'app et son historique.

Rien n'est signé par un certificat de l'éditeur, et la CI n'a jamais accès à un appareil.

## Compiler soi-même

1. Clone le dépôt et ouvre **ios/Eudes.xcodeproj**.
2. Utilise **Xcode 27 ou ultérieur**, avec un SDK et un simulateur iOS 27 installés.
3. Sélectionne le scheme **Eudes** et un simulateur iPhone, puis **Product → Run**.
4. Pour ton iPhone : dans le target **Eudes → Signing & Capabilities**, sélectionne ta Team et remplace `fr.eudes.app` par un identifiant disponible pour ton compte. Adapte également celui du target de tests si nécessaire.
5. Active le mode développeur de l'iPhone si Xcode le demande, puis lance l'app sur cet appareil.
6. Accepte la permission **Réseau local** lors de la première connexion.

Le projet n'a besoin ni de CocoaPods ni de Flutter. Le moteur PocketTTS utilise les frameworks Apple Core ML et AVFoundation, sans paquet Swift externe ; ses poids sont téléchargés séparément dans l'app après accord de l'utilisateur. La génération du projet via Python n'est pas nécessaire pour l'ouvrir.

## Connecter ton serveur

Dans **Connecter mon serveur** :

| Champ | Exemple à remplacer par tes valeurs |
|---|---|
| Nom | Mon serveur |
| Adresse de base | `http://192.168.1.20:8000/v1` |
| Clé API | Vide si ton serveur n'en exige pas |
| Autoriser HTTP | À activer explicitement pour cette URL HTTP |
| Modèle | Choisir après le test, ou saisir le nom publié par le serveur |

L'adresse est un exemple : aucune adresse réelle n'est préconfigurée. `/v1` n'est pas ajouté automatiquement ; il fait partie de l'URL de base renseignée. Ne saisis pas `/chat/completions` dans ce champ. Le serveur doit écouter sur son interface réseau locale et le pare-feu doit autoriser le port depuis l'iPhone.

Le client cible l'API **OpenAI Chat Completions**. Il peut donc dialoguer avec vLLM, llama.cpp, LM Studio ou Ollama **lorsque le serveur expose cette API compatible**, par exemple Ollama sur `http://192.168.1.20:11434/v1`. La compatibilité doit être vérifiée avec ta version du serveur. Ni API native Ollama `/api/chat`, ni authentification SSO ne sont implémentées.

Le choix du modèle est enregistré avec chaque conversation. Modifier le modèle par défaut du serveur s'applique aux nouvelles conversations. Choisir un autre serveur crée un espace de saisie neuf ; un ancien historique n'est pas automatiquement envoyé à un nouveau profil. Modifier l'adresse d'un profil existant modifie volontairement la destination de ce profil, y compris pour ses anciennes conversations.

## Frontière de confidentialité

- Toutes les requêtes passent par le client HTTP de l'app ; les redirections sont refusées, même vers une autre adresse privée.
- Aucune connexion au démarrage : les requêtes partent lors d'un test ou d'un envoi explicite.
- Sessions réseau éphémères : pas de cache disque, de cookies partagés ni d'identifiants de session automatiques. Aucune configuration de proxy applicative héritée.
- ATS conserve son comportement général, avec des exceptions HTTP limitées aux trois plages privées et à la boucle locale (iOS 17+) ; en plus de l'exception système, HTTP exige un consentement par profil. Aucun contournement des certificats HTTPS.
- L'historique et les profils sont dans `Application Support/EudesPrivate/workspace.json`, avec protection de fichiers complète et exclusion des sauvegardes du dossier et du fichier. Les personas, leur sélection active et leurs liens avec les conversations sont dans le fichier voisin `personas.json`, protégé et exclu des sauvegardes de la même façon, pour survivre à une réouverture par une version antérieure d'Eudes.
- Les clés sont dans le trousseau, `synchronizable=false`, `WhenUnlockedThisDeviceOnly`. Cette classe interdit la migration vers un autre appareil ; elle n'est pas une promesse d'absence de tout mécanisme de sauvegarde système du trousseau.
- Les fenêtres inactives sont masquées et la génération est arrêtée à la perte d'activité ; une réponse peut donc être interrompue en changeant d'app. La session vocale, elle, est conçue pour continuer en arrière-plan.
- Aucun export automatique, journal de prompts, chargement d'image Markdown distante, WebView, navigation web, télémétrie ni synchronisation iCloud applicative.

**Limites :** une adresse privée peut correspondre à un proxy qui contacte ensuite Internet. Eudes ne contrôle ni les sorties de ton serveur, ni les services iOS, le VPN, les claviers tiers, les captures d'écran ou les copies explicites. HTTP est en clair sur le réseau. La protection des fichiers dépend du verrouillage iOS et ne remplace pas un chiffrement applicatif indépendant. Aucun effacement forensique n'est promis. L'exclusion de sauvegarde implique qu'une perte de l'appareil peut entraîner la perte de l'historique.

## Validation sur Mac

Dans Xcode : **Product → Test** (`⌘U`). Les tests couvrent les adresses publiques et les formes d'URL ambiguës, HTTP explicite, le refus des redirections, l'encodage UTF-8 du streaming, les bornes de taille, les erreurs du flux, la persistance, l'exclusion de sauvegarde, le trousseau, le catalogue de modèles et les parcours vocaux.

Ou, à la racine du dépôt, avec le même script que GitHub Actions :

```bash
bash tools/test-ios.sh
```

Le script choisit un simulateur iPhone iOS 27 ou ultérieur installé et lance toute la suite XCTest du scheme **Eudes**, sur les sources du checkout courant. Les journaux et le rapport `.xcresult`, ouvrable dans Xcode, sont conservés dans `build/test-results/`. Le code de sortie reste en échec si la compilation ou un test échoue.

Pour imposer un simulateur, utilise `EUDES_SIMULATOR_ID=<UDID> bash tools/test-ios.sh`. `DEVELOPER_DIR` permet de sélectionner Xcode ; `EUDES_DERIVED_DATA_PATH` permet de réutiliser le cache de compilation. La signature du simulateur est ad hoc : aucun compte développeur ni certificat personnel n'est requis.

## Tests automatiques GitHub Actions

Le parcours de développement est le workflow GitHub par défaut : à chaque pull request ouverte, synchronisée ou repassée en « ready for review », les tests Python puis la suite XCTest tournent sur un runner macOS hébergé par GitHub (les brouillons ne déclenchent rien) : aucun runner auto-hébergé n'est utilisé, et une pull request venue d'un fork externe exige une approbation manuelle avant l'exécution du moindre job. La suite XCTest compile ses cibles de test ; aucune compilation Release de livraison ne suit automatiquement cette CI. Le check **iOS tests** est requis sur `main` : une suite rouge bloque la fusion.

Le test sur appareil se fait à la main depuis un Mac auquel l'iPhone est connecté : `APPLE_TEAM_ID=… bash tools/build-device.sh` puis `python3 tools/install-iphone.py install`, puis on teste et on valide la pull request sur le commit exact (étiquette `validé iPhone`). Aucun runner auto-hébergé n'est nécessaire, et la CI n'a jamais accès à un appareil. La fusion se fait via l'interface GitHub une fois la CI verte (aucune review approuvée n'est exigée). Un nouveau commit impose une nouvelle CI.

Voir [le mode d'emploi des deux parcours](docs/DELIVERY_WORKFLOWS.md). Les rapports XCTest sont conservés 14 jours, l'IPA 90 jours. Le contrôle léger `Workflow automation checks` vérifie les scripts sur les changements de `.github/workflows`, `tools` et `tests`.

## Suivi du projet GitHub

Le suivi du test sur iPhone se porte sur la PR avec les étiquettes `à tester sur iPhone` et `validé iPhone`. Lier chaque PR avec `Closes #123`. Aucun jeton de projet n'est requis : plus de transition automatique de projet.

## Périmètre

Ni App Store, ni compte, ni synchronisation entre appareils. Pas d'outil MCP, pas de statistiques de tokens détaillées. Les pièces jointes sont des images ou des documents texte (PDF, y compris numérisés avec OCR local sur l'appareil, Markdown, TXT, CSV, JSON, code source) ; pas de DOCX/XLSX ni de fichiers binaires. Le contexte complet des messages terminés est envoyé : si le serveur refuse un contexte trop long, crée une nouvelle conversation ou réduis la fenêtre. Les champs propriétaires de raisonnement sont ignorés ; le texte `delta.content` est affiché. Le serveur doit accepter `temperature`, `max_tokens` et le streaming SSE. Les modèles utilisant un autre contrat nécessiteront un adaptateur.

Les réglages de génération et le budget de contexte sont décrits dans [CONTEXT.md](docs/CONTEXT.md), le rendu du texte dans [RICH_MARKDOWN.md](docs/RICH_MARKDOWN.md).

## Composants embarqués

- La transcription locale en français utilise `SpeechTranscriber` / `SpeechAnalyzer` d'Apple sur iOS 26+, gérés par le système ; aucun poids tiers n'est embarqué.
- [PocketTTS](https://huggingface.co/kyutai/pocket-tts) par [Kyutai](https://kyutai.org) est un modèle de synthèse vocale local en français distribué sous [licence CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/) (attribution requise). Il est exécuté directement avec Core ML par le moteur Swift d'Eudes, sans dépendance au paquet FluidAudio. Le modèle est téléchargé après accord de l'utilisateur ; le tokenizer et la découverte du schéma sont adaptés de FluidAudio (Apache-2.0). Voir [le moteur Core ML](docs/POCKETTTS_COREML.md). Seules les voix à licence compatible commercial (CC0 / CC-BY-4.0) sont proposées.
- llama.cpp (MIT) est compilé via le paquet local `EudesLlama`. Les poids du catalogue ne sont jamais embarqués : ils sont téléchargés depuis Hugging Face, chacun sous sa propre licence, rappelée sur la ligne du modèle dans les réglages.
- Les licences complètes sont incluses dans `ios/Eudes/Resources/Licenses/`.

## Signaler un problème

Bugs et idées passent par les formulaires d'issue du dépôt, qui demandent le moteur utilisé, la version et l'appareil. Une **vulnérabilité** se signale en privé, par le rapport de sécurité de l'onglet **Security**, jamais dans une issue publique : voir [SECURITY.md](SECURITY.md).

Pour proposer du code : [CONTRIBUTING.md](CONTRIBUTING.md) — une issue par sujet, une branche par issue, et les commandes de test qui marchent sans Mac.

## Licence

Eudes est distribué sous **GNU General Public License, version 3** — ni « ou ultérieure », la version 3 seule. Le texte intégral est dans [LICENSE](LICENSE), conservé tel que publié par la Free Software Foundation ; le titulaire du copyright et la portée exacte sont dans [NOTICE](NOTICE). Tu peux utiliser, modifier et redistribuer l'application, à condition de publier tes modifications sous la même licence et de conserver la mention de copyright.

Une **permission supplémentaire**, prévue par la section 7 de la GPL, autorise en plus la distribution de l'application par les magasins d'applications (App Store, TestFlight) : voir [LICENSE-EXCEPTIONS.md](LICENSE-EXCEPTIONS.md). Elle ajoute un droit, ne retire rien, et chacun peut la retirer de sa propre copie.

Le texte de la licence et celui de cette permission accompagnent l'application, et les licences des modèles et des composants tiers embarqués sont réunies dans `ios/Eudes/Resources/Licenses/`.

<!-- retry -->

<!-- retry2 -->

<!-- retry3 -->

# retry4

# retry5
