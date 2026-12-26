# Journal des versions

Format : version marketing (numéro de build). Les numéros sont alloués par `tools/delivery_version.py` et le registre GitHub, jamais à la main — voir [la procédure de versionnement](docs/IPA_VERSIONING.md).

## En cours (`main`)

### Fonctionnalités
- **Branches légères** : duplication d'une conversation à partir d'un message, avec nouveaux identifiants et checkpoints remappés.
- **Reçus d'envoi** : métadonnées de transmission consultables depuis le badge de transparence (destination, transport, volume, état).
- **Share Extension** : partager du texte ou une URL vers Eudes via une extension iOS dédiée (App Group protégé).
- **Bibliothèque de documents locale** : gestion locale des documents importés, pièces jointes dans les conversations et extraction de texte PDF avec repli OCR via Vision.
- **Export sélectif et sauvegarde chiffrée** : export sélectif de conversations (avec métadonnées Markdown) et export chiffré compatible iCloud.
- **Personas et avatars locaux** : création de personas personnalisés avec avatars locaux, stockage séparé et prise en charge dans les conversations éphémères.
- **Conversations éphémères** : mode de discussion sans persistance locale.
- **Contrôles rapides iOS** : raccourcis et brouillons rapides depuis le Centre de contrôle et les actions système.
- **Rangement automatique** : classement automatique des conversations par dossiers.
- **Recherche Web** : prise en charge de DuckDuckGo avec notice explicite et possibilité de désactivation, plus limites de recherche configurables.
- **Appels d'outils et multimédia** : prise en charge des `tool_calls` SSE pour les modèles locaux et prise de photo directe depuis le composeur.

### Interface et ergonomie
- **Fluidification du streaming** : rendu plus fluide des réponses en continu, aperçu fiabilisé et publication cohérente du snapshot final lors des reprises.
- **Bloc de réflexion repliable** : extraction et affichage repliable des blocs de raisonnement (`<think>`) y compris imbriqués.
- **Badge de transparence** : indication claire du mode d'exécution actif (local ou distant) et de la limite de contexte utilisée (y compris avec le modèle Apple).
- **Couleur d'accentuation personnalisable** : préréglages, sélecteur de couleur et vérification du contraste WCAG.
- **Rendu Markdown amélioré** : conversion des tableaux HTML en Markdown et démarquage des blocs de code.
- **Catalogue de modèles simplifié** : classement par familles, filtre « Installés », téléchargement direct depuis la liste et réglages avancés séparés.

### Sécurité et confidentialité
- **Durcissement sécurité des modèles** : vérification renforcée des téléchargements de modèles locaux et conservation de l'empreinte SHA-256 entre deux lancements.
- **Verrouillage biométrique** : protection de l'accès à l'application par Face ID / Touch ID.
- **Robustesse face aux contenus externes** : neutralisation des sorties d'outils et durcissement du traitement des contenus externes.

### Moteur local et performances
- **Garde-fou thermique et batterie** : adaptation automatique des réglages du moteur local GGUF et des tâches en arrière-plan lorsque l'appareil chauffe ou est en mode économie d'énergie.
- **Cache de prompt et diagnostics** : réutilisation du cache de prompt entre les tours, mesures de performance du moteur local et métriques défensives.

## 1.111 (113) — première version publique

- Première version publiée d'Eudes : chat en streaming avec un serveur compatible OpenAI, modèle Apple sur l'appareil, modèles GGUF exécutés localement, images avec les modèles texte et vision, assistant vocal, recherche Web.
- Distribution hors App Store par sideloading ; licence **GNU GPL v3** avec une permission supplémentaire au sens de la section 7 pour les magasins d'applications.
- Compilation et tests sur des runners macOS hébergés par GitHub, sans runner auto-hébergé.
- Le développement antérieur à cette publication s'est fait dans un dépôt privé ; son journal n'est pas publié.

<!-- relance CI -->
