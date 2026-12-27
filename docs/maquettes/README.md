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
- `personas.html` / `.png` — personas avec petits avatars vectoriels vivants et customisables
  (silhouette, regard, accessoire, teinte), animations selon l'état du chat (repos,
  réflexion, réponse, recherche Web), routage vers le modèle LLM par défaut et surcharge
  ponctuelle via la pilule en haut du chat (issue #136).
- `conversation-ephemere.html` — mode conversation éphémère en mémoire uniquement
  (sans sauvegarde dans `workspace.json`) : trois points d'entrée (pilule sur l'accueil
  vide, menu « … », bouton dans l'historique), repères monochromes pointillés, option
  « Enregistrer dans l'historique » et confirmation à la sortie (issue #115).
- `verrouillage-biometrique-110.html` — verrouillage de l'app par Face ID / Touch ID,
- `export-chiffre-icloud-112.html` — export chiffré de l'historique par mot de passe
- `bibliotheque-documents-113.html` — bibliothèque locale de documents réutilisables, avec import opt-in, gestion et suppression automatique optionnelle (issue #113).
- `badge-transparence-111.html` — badge sous chaque réponse indiquant le moteur
- `accent-couleur-128.html` — sélecteur de couleur d'accentuation personnalisable dans Réglages → Apparence : 12 préréglages + par défaut système, color picker visuel + nom personnalisé, contraste WCAG affiché, thème Auto/Clair/Sombre cliquable, aperçu chat en direct (issue #128, PR #130).
- `brouillons-persistants-230.html` / `.png` / `-sombre.png` — brouillons texte conservés après fermeture de l'app : brouillon restauré dans le composeur du fil, brouillon de la conversation vierge sur l'accueil vide, repère discret « Brouillon » dans l'historique (activable) et disparition après envoi. Trois scénarios, bascule clair / sombre et données fictives françaises (issue #230).
- `changement-serveur-231.html` / `.png` / `-sombre.png` — changer de serveur dans une conversation non vide : le menu du modèle ouvre une confirmation, « Nouvelle conversation » (par défaut) garde l'ancien fil lié à l'ancien serveur et en ouvre un nouveau, « Continuer dans ce fil » annonce clairement que l'historique part vers le nouveau serveur ; le changement reste immédiat sur une conversation vide. Cinq états du parcours, historique proposant le serveur sous chaque fil, clair et sombre (issue #231).
- `recherche-historique-229.html` / `.png` / `-sombre.png` — recherche d'historique : extrait contextualisé du message trouvé avec le mot surligné, position du message et nom du document joint quand la correspondance vient de son texte extrait ; ouverture directe de la conversation sur le message trouvé mis en évidence quelques secondes ; état sans résultat. Quatre écrans en clair et en sombre, recherche filtrable sans accents et mise en évidence rejouable (issue #229).
- `branches-legieres-208.html` — nouvelle conversation depuis un message (issue #208) : appui long sur un message → « Repartir de ce message… » → feuille « Nouvelle conversation » (titre éditable, dernier message modifiable, créer seule ou régénérer) → badge « À partir de … » dans l'historique. La logique est déjà mergée (PR #203) ; cette maquette couvre la partie UI.
