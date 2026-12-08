# Maquettes

Plans d'écran produits **avant** le code, pour discuter d'une direction sans dépenser un
build. Ce ne sont pas des captures de l'application : la galerie des captures réelles
reste [`../GALLERY.md`](../GALLERY.md).

Une maquette à main levée est acceptée ici si elle reste fidèle aux teintes de
`ios/Eudes/UI/DesignSystem.swift` et aux libellés réellement prévus — une maquette qui
promet un écran qui n'existe pas coûte plus cher qu'elle ne rapporte.

## Fichiers

- `catalogue-familles.png` — catalogue rangé par familles, avec trois raccourcis par
  usage en tête (issue #31).
- `points-forts-catalogue.png` — avant / après du catalogue : le badge « Vision » ne
  reste sur la famille que si **toute** la famille lit les images, et le point fort de
  chaque modèle s'affiche sous sa ligne (PR #39).
- `poids-modeles-catalogue-43.html` / `.png` — avant / après du catalogue : jauge de
  poids à cinq segments, sections par rôle et ligne « Afficher plus » (issue #43).
- `poids-modeles-accueil-43.html` / `.png` — avant / après de l'écran principal, avec la
  jauge compacte sous les lignes de modèles (issue #43).
- `rangement-automatique-conversations.html` — le rangement automatique en quatre
  écrans : plan à cocher case par case, bandeau d'annulation complet, réglages avec
  profondeur et modèle d'analyse ; jamais de déplacement silencieux (issue #45).
- `catalogue-simplifie.html` / `.png` / `-sombre.png` — les deux écrans du choix d'un
  modèle, dans un seul flux : « Modèles et serveurs » (modèle actuel en tête, trois
  usages, modèles téléchargés) et « Choisir un modèle » (un seul ordre du plus léger au
  plus lourd, poids écrit en clair, filtres Texte / Images / Installés, un geste par
  ligne). Interactions réelles : sélection, téléchargement simulé avec progression,
  fiche « i » avec suppression, clair et sombre (issue #49). Le code correspondant est
  dans `ios/Eudes/UI/SettingsView.swift` (PR #50).
- `menu-modeles-conversation.html` / `.png` / `-sombre.png` — le menu de la conversation :
  la capsule du modèle, Apple Intelligence, les modèles installés avec leur taille, la
  coche du modèle actif et « Tous les modèles ». Quatre états (aucun, un, trois, six
  modèles installés), sélection réelle et bascule clair / sombre (issue #49, PR #50).
  Une comparaison des trois densités de ligne — taille seule, niveau en mots, jauge
  complète — aide à trancher la place du poids dans ce menu.
- `catalogue-direct.html` — les modèles sur une seule page : la carte du modèle actuel
  mène directement au catalogue, qui porte les filtres Tous / Texte / Images / Installés
  (avec son compte) et une ligne Apple Intelligence hors liste triée par poids. La
  section « Modèles téléchargés » et la ligne « Tous les modèles » disparaissent ; le
  troisième téléphone montre le catalogue ouvert sur « Installés » (suite de la PR #50).
- `joindre-documents.html` / `.png` — joindre un PDF, un Markdown, un CSV ou un fichier
  texte : choix dans Fichiers, puces retirables, lecture locale, feuille « texte
  extrait » et états d'erreur (PDF scanné, limite de trois documents, format refusé).
  Scénarios réels et bascule clair / sombre (issue #78).
- `verrouillage-biometrique-110.html` — verrouillage de l'app par Face ID / Touch ID,
  en comparatif avant / après des retours de revue : écran de verrouillage opaque
  (fig. 1b) plutôt que flouté (fig. 1a), repli sur le code de l'appareil, et réglages
  « Confidentialité » avec deux moments distincts — au lancement / au retour de
  l'arrière-plan (fig. 2b) au lieu du doublon de libellé (fig. 2a) — et la « protection
  des données à l'écran » ramenée à une ligne informative (issue #110).
- `export-chiffre-icloud-112.html` — export chiffré de l'historique par mot de passe
  (feuille de saisie, partage AirDrop / Fichiers, restauration avec aperçu avant
  remplacement) et sauvegarde iCloud chiffrée de bout en bout, désactivée par défaut avec
  consentement explicite et état affiché : case à cocher native accessible au clavier,
  trois états distincts (non configurée / active / désactivée) et double mode de clé —
  synchronisée via le trousseau iCloud ou strictement locale (« la clé ne quitte jamais
  l'iPhone » affiché uniquement dans ce second cas) (issue #112).
- `bibliotheque-documents-113.html` — bibliothèque de documents réutilisables sur
  l'appareil : liste avec poids et conversations liées (opt-in par document), jointure
  depuis le composeur, fiche de gestion avec suppression et suppression automatique
  désactivée par défaut (issue #113).
- `badge-transparence-111.html` — badge sous chaque réponse indiquant le moteur
  (Apple / GGUF local / profil de serveur) et la recherche Web effectuée, plus
  récapitulatif local dans les réglages de la conversation (issue #111).
