# Tasks

Vérification de compilation utilisée partout : `xcodebuild -project Feather.xcodeproj -scheme Feather -destination 'generic/platform=iOS' build` → BUILD SUCCEEDED. Le projet n'a pas de cible de tests : les comportements sont vérifiés sur l'iPhone.

## 1. GitHub App (owner)

- [ ] 1.1 Owner : sur github.com > Settings > Developer settings > GitHub Apps > New GitHub App, créer l'app (nom libre, Homepage URL du fork, Webhook désactivé, device flow activé, Repository permissions > Contents : Read-only, « Only on this account ») puis l'installer sur `lukasdcns/chilliptv` seulement ; donner le Client ID

## 2. Session et device flow

- [x] 2.1 Créer `GitHubSession` et sa lecture / écriture / suppression dans le Keychain ; vérifier la compilation
- [x] 2.2 Créer `actor GitHubOAuth` : demande du code, attente (intervalle, `slow_down`, `expired_token`, `access_denied`, annulation), lecture du login ; vérifier la compilation
- [x] 2.3 Ajouter `refreshIfNeeded()` (seuil 30 min, sérialisé, effacement de la session sur erreur OAuth, conservation sur erreur réseau) ; vérifier la compilation
- [x] 2.4 Faire renvoyer à `GitHubAuth.token` l'accès de la session non échu, sinon `nil` ; retirer le token collé (fonctions et clé `token`, effacée au lancement) ; vérifier la compilation

## 3. Déclencheurs du renouvellement

- [x] 3.1 Appeler `refreshIfNeeded()` au retour au premier plan, au début de `checkForUpdates`, avant l'ajout d'une source et avant le téléchargement d'une URL GitHub ; vérifier la compilation

## 4. Écran

- [ ] 4.1 Remplacer la section du token collé de `GitHubView` par la section « Compte GitHub » et la feuille de connexion, chaînes FR dans `Localizable.xcstrings` (ajout en fin de fichier, sans tri) ; vérifier la compilation
- [ ] 4.2 Vérifier sur l'iPhone : connexion par code, login affiché, annulation, refus sur github.com, déconnexion

## 5. Bout en bout

- [ ] 5.1 Sur l'iPhone, connecté par OAuth : ajouter la source privée de chilliptv et installer l'app (la release privée se télécharge avec Contents: read)
- [ ] 5.2 Vérifier le renouvellement : ramener Feather au premier plan plus de 8 h après la connexion et lancer « Check for Updates » sans se reconnecter

## Workflow follow-up

- Travailler sur une branche dédiée ; commiter avec l'identité lukasdcns, sans aucune mention d'outil d'assistance.
- Archiver après validation sur l'iPhone, avec `github-private-sources`.
