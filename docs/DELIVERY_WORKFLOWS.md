# Développement et validation iPhone

## Développement

Workflow GitHub par défaut : à chaque pull request ouverte, synchronisée ou repassée en « ready for review », la CI lance les tests Python, la suite XCTest complète puis les tests UI Maestro sur un unique runner macOS hébergé par GitHub (`ios.yml`). Les brouillons ne déclenchent rien. Sur `merge_group`, seule la suite XCTest est exécutée (Maestro est sauté pour garder la merge queue rapide). Une CI en échec bloque la fusion si le check est requis. Les demandes de changements d’une review sont bloquantes via les protections de branche.

### Relances CI et diagnostic des annulations

Pour relancer un job échoué ou annulé (incident de runner, contrainte de capacité), utiliser la commande GitHub CLI en espaçant les tentatives plutôt que de pousser des commits artificiels (`<!-- relance CI -->`) qui relancent toute la CI et saturent les runners :

```bash
gh run rerun <run-id> --job <job-id>
```

En cas d’annulation ou d’échec suspect sur un runner macOS `xcode-27`, relever et consigner :
- les annotations GitHub Actions du run (notamment `not acquired` ou `capacity constraints`) ;
- la version d’image du runner (`ImageOS` / `ImageVersion`) et le contenu de `environment.log` présents dans l’artefact `ios-test-logs-*`.

### Mutualisation XCTest et Maestro

XCTest et Maestro s’exécutent séquentiellement dans le même job `iOS tests` (`ios.yml`) afin de réutiliser le build `DerivedData` et le simulateur déjà démarré, et de diviser par deux la consommation simultanée de runners `xcode-27`.

Dans un premier temps, l’étape Maestro reste **non bloquante** (`continue-on-error: true`, avec avertissement et artefact `maestro-ui-screenshots-*`). Les critères qui justifieraient de la rendre bloquante sont :
- un taux de faux positifs nul ou négligeable sur au moins 20 runs consécutifs sur `pull_request` ;
- un temps d’exécution maîtrisé (installation + scénarios sous 5 minutes) ;
- des diagnostics exploitables et reproductibles en cas d’échec (rapport JUnit et captures disponibles sans bruit de démarrage du driver).

Deux caches accélèrent ce parcours : la tranche simulateur de llama.cpp (`ios/Packages/EudesLlama/Artifacts`) et `build/DerivedData`. GitHub limite un cache créé par une pull request à sa propre référence de fusion : une PR ne peut donc pas réutiliser le cache d’une autre. `ios-cache.yml` s’exécute à chaque fusion sur `main` qui touche les fichiers iOS et publie ces deux caches sur la branche par défaut, que toute PR restaure. Sur `ios.yml`, `build/DerivedData` est restauré en lecture seule (`actions/cache/restore`) afin d’éviter d’encombrer le quota de 10 Go du cache à chaque push ; `tools/restore_git_mtimes.py` normalise les dates de modification des sources d’après Git afin que `xcodebuild` ne recompile que les fichiers modifiés, et `tools/test-ios.sh` chevauche le démarrage du simulateur avec `build-for-testing` avant de lancer `test-without-building`. En CI, `LLAMA_BUILD_SLICES=simulator` ne compile que la tranche simulateur, la seule chargée par les tests ; la tranche appareil reste produite par défaut pour les builds locaux et exigée par `tools/build-device.sh`. La technique est inspirée de [l’optimisation de la CI de llama.cpp](https://huggingface.co/blog/ggml-org/llama-cpp-ci-buckets).

Pour garder le garde-fou de fusion, le check **iOS tests** doit figurer dans les status checks requis de `main` (protection de branche), comme le sont déjà `Workflow automation checks` et `Personal data check`.

### Captures d'écran automatiques sur les PR

La suite `EudesTests` inclut des captures d'écran déterministes des écrans clés en mode clair et sombre (`ios/EudesTests/UIScreenshotTests.swift`), générées avec des données strictement fictives dans `build/test-results/screenshots/`.

- Après `iOS tests`, un job léger sur `ubuntu-latest` (`publish-screenshots` dans `ios.yml`) compare ces PNG aux captures de référence de `main` via `tools/ci_screenshots.py` (tolérance anti-bruit de 0,1 % des pixels).
- Les écrans modifiés ou nouveaux sont publiés sur la branche orpheline `ci-screenshots` (dossier `pr-<numéro>/`), puis affichés directement dans un unique commentaire mis à jour sur la PR (tableau Avant / Après, ou mention « aucun changement visuel détecté »).
- À chaque fusion sur `main` touchant iOS, `ios-cache.yml` met à jour les captures de référence (`main/` sur `ci-screenshots`). À la fermeture ou fusion d'une PR, `ios-screenshots-cleanup.yml` supprime automatiquement son dossier `pr-<numéro>/`.
- Les PR purement documentaires sautent la génération et ne reçoivent pas de commentaire.

## Tests sur iPhone

Le test sur appareil est manuel. Depuis un Mac auquel l’iPhone est connecté :
```bash
APPLE_TEAM_ID=XXXXXXXXXX bash tools/build-device.sh
python3 tools/install-iphone.py install
```

L’identifiant de l’iPhone connecté et la version à installer sont détectés tout seuls (un seul appareil connecté, valeurs de `ios/Version.xcconfig`) ; `IPHONE_DEVICE_ID`, `DELIVERY_VERSION` et `DELIVERY_BUILD` restent utilisables pour forcer une valeur. `python3 tools/install-iphone.py preflight` affiche la version installée et la version cible sans rien modifier.

Ces scripts lisent la version déjà installée, refusent un retour en arrière, compilent avec le certificat configuré, vérifient app et widget, installent en place puis relisent la version. Aucun runner GitHub ni secret du dépôt n’est impliqué : la machine est celle de la personne qui teste, et elle n’est pas joignable depuis la CI.

Une installation ne prouve ni lancement ni gestes ni microphone/Siri/VoiceOver. Ces fonctions se testent à la main selon les critères d’acceptation.

L’état du test sur appareil se porte sur la PR avec deux étiquettes :

- `à tester sur iPhone` — un test physique est attendu avant fusion (équivalent de l’ancien `iphone-requis`) ;
- `validé iPhone` — posé par la personne ayant testé sur appareil (aucune review `APPROVED` n'est exigée).

En cas de défaut constaté, retirer `validé iPhone` et rouvrir la review ; une review GitHub « Request changes » bloque également la fusion.

## Compilation et livraison

`build-ipa.yml` reste autonome : déclenché manuellement ou sur tag `v*`, il réserve les numéros de livraison sur `ubuntu-latest` via `tools/delivery_version.py` (branche orpheline `eudes-delivery-versions`, indépendante de tout projet) puis produit un IPA non signé sur `xcode-27`. Rien à détacher.

La fusion se fait via l’interface GitHub (bouton Merge) une fois la CI verte, sous réserve des protections de branche. Une automation dédiée existe aussi : le workflow `merge-pr.yml` (`workflow_dispatch`, entrée `pr_number`) vérifie que la PR est ouverte, non brouillon, issue du dépôt (pas d’un fork), mergeable, et que les checks requis de `main` sont au vert sur le commit head ; il fusionne alors en merge commit sans contourner la protection de branche, puis pose un commentaire d’audit neutre (numéro de run, commit de merge, horodatage). Un agent IA peut lancer ce workflow pour une PR à la fois, sans confirmation humaine préalable, dès que la PR est ouverte, non brouillon, mergeable et que les checks requis sont au vert sur le commit head (voir `AGENTS.md`) ; aucun autre dispatch de workflow n’est autorisé aux agents.

Sur `main`, la merge queue rejoue les checks requis sur un commit `merge_group` temporaire. GitHub Actions ne déclenche aucun workflow pour les événements `merge_group` provoqués par `GITHUB_TOKEN` : si `merge-pr.yml` enfile la PR avec ce jeton, aucun check requis ne démarre, la merge queue retire la PR après `checks_timed_out` (environ 63 min) et l’attente échoue. Le workflow utilise donc `GITHUB_TOKEN` pour les vérifications et le commentaire d’audit, mais un jeton distinct (`PROJECT_AUTOMATION_TOKEN`, PAT ou jeton d’application GitHub) pour l’enfilage et la fusion ; il échoue immédiatement si ce secret manque et, pendant l’attente, signale sans attendre 80 min toute expulsion de la file (`checks_timed_out`, `failed_checks`, `manual`, etc.). En cas d’expulsion, corrigée la cause (CI rouge, conflit, etc.), relancer le workflow.

## Configuration

- Runners hébergés par GitHub : `xcode-27` pour Xcode et les tests, `ubuntu-latest` pour les checks d’automatisation ; `gh` et Python 3 disponibles sur les deux. La signature Apple est fournie par les secrets du dépôt.
- Aucune variable d’appareil n’est nécessaire en CI : la CI ne voit jamais d’iPhone. `IPHONE_DEVICE_ID`, `APPLE_TEAM_ID`, `DELIVERY_VERSION` et `DELIVERY_BUILD` ne servent qu’aux scripts lancés à la main sur un Mac.
- Secret `PROJECT_AUTOMATION_TOKEN` requis par `merge-pr.yml` pour enfiler et fusionner la PR via la merge queue : jeton distinct de `GITHUB_TOKEN` (PAT ou jeton d’application GitHub) avec écriture sur le dépôt et les pull requests. `GITHUB_TOKEN` reste utilisé pour les vérifications et le commentaire d’audit.
- Status checks requis de `main` : `Workflow automation checks`, `Personal data check`, `iOS tests`.

Références : [déclenchement pull_request](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#pull_request), [protection de branche](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches), [GITHUB_TOKEN](https://docs.github.com/en/actions/concepts/security/github_token).
