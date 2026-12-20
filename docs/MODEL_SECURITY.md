# Sécurité des modèles locaux

Ce document décrit comment Eudes vérifie ce qu'il télécharge et exécute localement :
modèles GGUF (llama.cpp) et assets Core ML de PocketTTS. L'objectif est fail-closed :
toute incertitude bloque le chargement, jamais l'inverse.

## Principes

- **Épinglage immuable** : chaque modèle est décrit par un dépôt Hugging Face et une
  révision (SHA de commit, 40 hex) ; chaque fichier par sa taille et son empreinte
  SHA-256. Voir `LocalModelCatalog` et `tools/model-security-manifest.json`.
- **Vérification avant chargement** : les fichiers sont re-vérifiés avant tout
  chargement (llama.cpp ou Core ML), pas seulement au téléchargement.
- **Détection des remplacements à taille identique** : le cache persistant
  (`LocalModelFileStore.VerificationCache`) lie chaque empreinte au couple
  (inode, `ctime`) du fichier. Un remplacement change l'inode, une réécriture change
  le `ctime` — que l'espace utilisateur ne peut pas antidater.
- **Double empreinte en une passe** : `LocalModelFileStore.digests` calcule SHA-256
  et SHA-1 Git (`blob <taille>\0<contenu>`) en une seule lecture, mutualisé entre les
  GGUF (SHA-256) et les assets PocketTTS LFS (SHA-1 Git).
- **Gabarits épinglés dans le bundle** : le prompt est construit à partir de
  `ios/Eudes/Resources/ChatTemplates/<id>.jinja`, embarqué et épinglé par SHA-256 dans
  le manifeste. Le gabarit lu dans le GGUF (`tokenizer.chat_template`) n'est plus
  utilisé pour construire le prompt ; il n'est comparé que par le scan local.
- **Fail-closed llama.cpp** : `llama_chat_apply_template` (b12236) est un moteur
  legacy, pas un interpréteur Jinja. Un gabarit non reconnu renvoie `nil` et le prompt
  échoue en `templateUnsupported` — jamais de repli silencieux vers ChatML. Actuellement,
  les gabarits **Gemma 4 E2B/E4B ne sont pas reconnus** et échouent donc en
  `templateUnsupported` ; les 10 autres gabarits épinglés rendent.

## Manifeste

`tools/model-security-manifest.json` couvre **12 modèles et 16 assets** :

- pour chaque modèle : dépôt, révision, assets (fichier, taille, SHA-256), gabarit
  épinglé (fichier, SHA-256), état du scan local (`fullLocalScan`) et empreinte du
  rapport (`reportSHA256`) ;
- `deniedModels` : modèles retirés du catalogue.

### Assets existants (grandfathered)

Les assets déjà distribués avant ce manifeste ont `fullLocalScan: "not-run"` et
`reportSHA256: null`. **Tout nouvel asset exige `fullLocalScan: "clean"` avec
l'empreinte SHA-256 du rapport de scan.**

### Modèles refusés

**Bonsai 8B** (`prism-ml/Ternary-Bonsai-8B-gguf`, révision
`c2aefbeb4b24469cd11579c3384b990404c17a30`) est retiré du catalogue et placé dans
`deniedModels` après des anomalies structurelles du GGUF confirmées par deux parseurs
indépendants. Il ne doit être réintroduit qu'après un scan local complet `CLEAN`
(`scan-local`) et une revue du gabarit épinglé.

### Faux positif documenté

Le signal `low_effort` remonté par gguf-radar sur Granite 4.2 3B est un **faux positif**
dans le contexte Eudes : il correspond au niveau d'effort de raisonnement du modèle,
pas à un contenu dangereux. Il est documenté ici et dans le manifeste ; il ne bloque
pas un rapport par ailleurs `CLEAN`.

## Commandes

```sh
# Contrôles statiques hors ligne (exécutés par la CI, aucun téléchargement) :
python3 tools/model_security.py verify

# Scan local complet d'un GGUF déjà téléchargé (manuel, jamais en CI) :
python3 tools/model_security.py scan-local /chemin/vers/modele.gguf --model-id lfm3-text
```

`verify` contrôle : cohérence manifeste ↔ catalogue Swift (12 modèles, 16 assets,
révisions 40 hex, SHA-256 64 hex), présence et empreinte des 12 gabarits épinglés,
`deniedModels` (bonsai_8b refusé et absent du catalogue), ressource Xcode
`Eudes/Resources/ChatTemplates`, étape CI `model_security.py verify`, et câblage Swift
(re-vérification PocketTTS et moteur).

`scan-local` exécute le scanner épinglé **gguf-radar==0.2.7** sur un fichier local et
refuse (code de sortie 1) : tout rapport non `CLEAN`, tout fichier non analysé, toute
erreur de rapport, tout checksum incorrect, toute empreinte de scanner autre que la
version épinglée, et tout gabarit extrait du GGUF différent du gabarit épinglé. En cas de
succès, il imprime l'empreinte SHA-256 du rapport à épingler dans le manifeste
(`fullLocalScan: "clean"`, `reportSHA256: <empreinte>`).

La CI (`automation-checks.yml`) n'exécute que `verify` : aucun modèle n'est téléchargé
en CI. `scan-local` exige les poids locaux et reste manuel. Ne lancez pas de
téléchargement massif de GGUF pour scanner : un scan par modèle suffit, sur un Mac.

## Tests

- `tests/test_model_security.py` : tests du manifeste et du scan avec un **faux
  scanner injecté**, sans réseau (CLEAN accepté ; non-CLEAN, fichier non analysé,
  erreur de rapport, checksum faux, gabarit différent, mauvaise version de scanner
  tous refusés).
- `ios/EudesTests` : `testPinnedTemplatesLoadAndLlamaCppSupportIsFailClosed`
  (gabarits du bundle pour les 12 modèles ; rendu llama.cpp pour 10, `nil` pour
  Gemma 4 E2B/E4B), `testGemma4PromptFailsClosedInsteadOfFallingBackToChatML`,
  `testDeniedModelsAreExcludedFromTheCatalogue`, tests de cache dual SHA-256/SHA-1 Git
  avec migration des anciennes entrées, tests PocketTTS de re-vérification
  (fichiers manquants, mauvaise taille, annulation propagée).

## Limites connues

- Les gabarits épinglés ont été transcrits depuis les révisions amont épinglées ; la
  comparaison octet par octet avec le gabarit embarqué dans chaque GGUF est faite par
  `scan-local` (non exécuté pour les assets existants, `not-run`).
- XCTest requiert macOS/Xcode 27 (CI `ios.yml`) ; les contrôles Python et `verify`
  tournent partout.
