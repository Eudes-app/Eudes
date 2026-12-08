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

Lire [AGENTS.md](AGENTS.md), puis le [skill de suivi Eudes](.agents/skills/eudes-development-cycle/SKILL.md),
avant de modifier le dépôt ou d'en rapporter l'avancement. Ce dépôt est public : aucun nom, adresse,
e-mail, identifiant d'appareil, adresse réseau privée réelle, jeton ou clé ne doit y être écrit.
