# Revue de code

Plan de revue des pull requests, complémentaire de [CONTRIBUTING.md](../CONTRIBUTING.md) et du gabarit de PR. Les parcours de livraison et la validation iPhone sont dans [DELIVERY_WORKFLOWS.md](DELIVERY_WORKFLOWS.md), la carte du code dans [ARCHITECTURE.md](ARCHITECTURE.md), les règles absolues dans [AGENTS.md](../AGENTS.md).

## Objectifs

- Confidentialité par défaut : aucune donnée personnelle, aucun secret, nulle part dans ce dépôt public.
- Architecture respectée : état dans `AppStore` (`@MainActor`), services sans SwiftUI, moteurs interchangeables derrière leurs protocoles.
- Zones à risque protégées : réseau (TLS, redirections, boucle locale), persistance (trousseau, protection de fichiers), moteur llama.cpp (concurrence, mémoire).
- Testabilité : fixtures par protocoles, aucun appel réseau réel dans les tests.

## Rôles

| Rôle | Responsabilité |
|---|---|
| Auteur | Gabarit de PR rempli, issue liée (`Closes #N`), auto-revue du diff avant de demander la revue |
| Relecteur principal | Revue de fond : architecture, sécurité, qualité du code |
| Relecteur secondaire (si UI ou voix) | Interface, accessibilité (VoiceOver), libellés en français |
| Mainteneur | Décision de test iPhone (`à tester sur iPhone`) ; aucune approbation de review n'est requise pour la validation finale |

## Déroulement d'une revue

1. **Avant la PR** : branche nommée `pseudo/sujet-court`, une issue par sujet, vérifications locales (`python3 -m unittest discover -s tests -v`, compilation si possible).
2. **Ouverture** : gabarit rempli, CI lancée automatiquement (brouillon = rien ne part).
3. **Revue** : commentaires classés par sévérité (voir ci-dessous) ; l'auteur corrige sur la même branche sans réécrire l'historique déjà relu.
4. **Validation** : checks requis de `main` au vert sur le commit head (`iOS tests`, `Workflow automation checks`, `Personal data check`) ; aucune review `APPROVED` n'est exigée ; test iPhone manuel au même SHA si l'étiquette `à tester sur iPhone` est posée.

## Checklists

### Données personnelles et secrets (bloquant absolu)

- Aucun nom, e-mail, UDID, Team ID, adresse privée réelle, jeton ou clé dans le diff, les commits, les captures.
- Valeurs d'exemple admises : `192.168.1.20`, plages RFC 5737, adresses `noreply.github.com`.
- Identité de commit en adresse `noreply.github.com`.
- Le contrôle automatique (`tools/check_personal_data.py`, hook pre-commit et CI) complète la relecture humaine, ne la remplace pas.

### Réseau (`LocalAPIClient`, `SSEDecoder`, `WebSearchClient`)

- Session éphémère par opération : pas de cache disque, pas de cookies partagés.
- Toute redirection refusée (`NoRedirectDelegate`) ; validation TLS système conservée.
- HTTP accepté seulement vers les plages privées et la boucle locale, avec consentement par profil.
- SSE borné en taille, erreurs de flux remontées.

### Persistance et trousseau

- Clés d'API dans le trousseau (`synchronizable=false`, `WhenUnlockedThisDeviceOnly`).
- Données dans `EudesPrivate` avec protection de fichiers complète, exclus des sauvegardes.
- Modèles GGUF vérifiés par SHA-256 à l'installation ; aucun journal de prompts sur disque.

### Concurrence

- UI et état sur le `MainActor` ; appels longs en `Task` annulables.
- `LocalLlamaEngine` en `actor` : chargement, génération et déchargement sérialisés.
- Aucun écrit d'état depuis un fil de fond ; progression diffusée par callback `@MainActor`.

### Moteurs et documents

- Les trois moteurs restent interchangeables derrière `EudesAPIClient`.
- Les réponses partielles ne sont pas réinjectées dans le contexte.
- Modèles locaux : révisions et empreintes épinglées, re-vérification avant chargement (y compris PocketTTS avant Core ML), gabarits de prompt issus du bundle épinglé et non du GGUF, échec franc en `templateUnsupported` quand llama.cpp ne reconnaît pas le gabarit (Gemma 4 E2B/E4B), modèles de `deniedModels` hors catalogue. `python3 tools/model_security.py verify` doit passer ; voir [MODEL_SECURITY.md](MODEL_SECURITY.md).
- Documents : limites appliquées à la lecture (20 Mo PDF, 2 Mo texte, 32 Ko par document, 64 Ko au total). Le fichier d'origine n'est conservé qu'après opt-in dans la bibliothèque privée (200 Mo au total), exclu des sauvegardes et jamais envoyé.

### Interface et accessibilité

- Libellés en français, sans emoji ; thème clair/sombre respecté.
- VoiceOver, gestes, microphone et Siri couverts quand la PR touche la voix.
- Visuel avant/après joint à l'issue pour tout changement d'écran.

### Tests et livraison

- Nouveau comportement couvert dans `ios/EudesTests` via des fixtures.
- `tests/` à jour si `tools/` change.
- Aucune modification des workflows CI, des étiquettes ou des protections de branche.
- Messages de commit courts, en français, à l'impératif, une ligne.

## Sévérités des commentaires

| Niveau | Signification | Action |
|---|---|---|
| Bloquant | Donnée personnelle, faille de sécurité, compilation ou test requis cassé | Corriger avant toute fusion |
| Majeur | Architecture non respectée, régression de confidentialité, test critique manquant | Corriger avant fusion |
| Mineur | Lisibilité, nommage, style | Corriger si possible, sinon noter |
| Suggestion | Amélioration optionnelle | Discussion ouverte |

## Blocage de fusion

Une pull request ne fusionne que si :

- le check `iOS tests` est vert sur le SHA revu ;
- aucun commentaire Bloquant ou Majeur n'est ouvert ;
- le gabarit est complet, case données personnelles cochée ;
- le test iPhone est fait au même SHA si l'étiquette `à tester sur iPhone` est posée.

## Rituels

- **Taille** : une PR = une issue = un sujet ; les gros sujets sont découpés.
- **Délai** : première revue sous 48 h ouvrées ; l'auteur répond à chaque commentaire (corrigé ou discuté).
- **Auto-revue** : l'auteur relit son propre diff avant de demander la revue.
- **Historique** : ne pas réécrire une PR déjà relue sans le dire, cela invalide la revue.

## Revues périodiques du dépôt

En complément de la revue par PR, des passes périodiques couvrent l'ensemble du code en lecture seule (issues #92 et #83). Une passe ne modifie aucun fichier : elle produit une issue de suivi ou des commentaires.

- **Déclenchement** : une passe s'ouvre quand 10 pull requests fusionnées touchant `ios/` ou `docs/` se sont accumulées depuis la dernière passe, avec un plafond de 30 jours si le dépôt ralentit. Le volume, pas le calendrier, déclenche la revue.
- **Comptage** : en git, sur les commits du premier parent de `main` (diff `^1..commit` pour chaque merge, plus les commits directs) ; pas par l'API, dont la liste des fichiers d'une PR est plafonnée. Une PR ne compte que si elle touche `ios/` ou `docs/`.
- **Périmètre et compteurs** : tout le code Swift hors paquet `ios/Packages` et hors tests, racine d'`ios/` incluse. Les compteurs sont calculés avec cette définition unique et consignés à chaque passe (repère initial : 67 fichiers, 23 348 lignes).
- **Contenu d'une passe** : sécurité, refactorisation, code mort, confidentialité. La confidentialité comprend un scan plein arbre avec `tools/check_personal_data.py` (tout l'arbre et l'historique, pas seulement le diff d'une PR). Le balayage des symboles morts inclut une confirmation manuelle des symboles imposés par des protocoles.
- **Rotation** : une passe sur quatre lit un module en rotation listé dans [ARCHITECTURE.md](ARCHITECTURE.md) ; la refactorisation est traitée à une passe sur trois.
- **Journal** : la date et le commit de la dernière passe sont consignés dans une issue journal dédiée, référence du comptage suivant.
