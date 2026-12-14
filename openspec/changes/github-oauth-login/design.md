# Design

## Context

- `GitHubAuth` (change `github-private-sources`) lit un token manuel du Keychain (`Feather.GitHub` / `token`) et l'ajoute de façon synchrone aux requêtes autorisées, via `NBFetchService.requestModifier`, `redirectModifier` et `DownloadManager`.
- Device flow d'une GitHub App, d'après la doc GitHub :
  - `POST https://github.com/login/device/code?client_id=…` → `device_code`, `user_code` (`XXXX-XXXX`), `verification_uri`, `expires_in` (900 s), `interval` (5 s) ;
  - `POST https://github.com/login/oauth/access_token` avec `client_id`, `device_code`, `grant_type=urn:ietf:params:oauth:grant-type:device_code` ; erreurs `authorization_pending`, `slow_down` (+5 s, nouvel `interval`), `expired_token`, `access_denied`, `device_flow_disabled` ;
  - jeton d'accès 8 h (`expires_in` 28800), jeton de renouvellement 6 mois ; renouvellement `grant_type=refresh_token` avec `client_id` et `refresh_token`, `client_secret` non requis pour un jeton issu du device flow ; chaque renouvellement invalide l'ancien jeton de renouvellement ;
  - le jeton n'accède qu'aux dépôts où l'app est installée, avec ses seules permissions.
- Le device flow doit être activé dans les réglages de l'app.

## Goals / Non-Goals

**Goals:**
- `GitHubAuth.authorize` reste synchrone : le renouvellement se fait en amont, pas dans le chemin de chaque requête.

**Non-Goals:**
- Réessayer automatiquement une requête qui a reçu un 401.

## Decisions

1. **Session** : `struct GitHubSession: Codable { accessToken, accessExpiry, refreshToken, refreshExpiry, login }`, encodée en JSON dans le Keychain (`Feather.GitHub` / `session`, `AfterFirstUnlockThisDeviceOnly`). 
2. **`actor GitHubOAuth`** : `startDeviceFlow()`, `poll(...)`, `refreshIfNeeded()`, `signOut()`. L'acteur sérialise les renouvellements : comme le jeton de renouvellement est à usage unique, deux renouvellements simultanés déconnecteraient l'utilisateur. Requêtes avec `Accept: application/json`.
3. **Quand renouveler** : `refreshIfNeeded()` renouvelle si l'accès expire dans moins de 30 min. Appelé au retour au premier plan (`scenePhase == .active`), au début de `UpdateManager.checkForUpdates`, avant l'ajout d'une source et avant `DownloadManager.startDownload` d'une URL GitHub. Alternative écartée : renouveler dans `authorize` (synchrone, appelé depuis des files réseau) ou réessayer sur 401 (trois chemins réseau à modifier).
4. **Échec du renouvellement** : une réponse d'erreur OAuth (`bad_refresh_token`, etc.) efface la session et publie l'état « reconnexion requise » ; une erreur réseau garde la session et réessaiera au prochain déclenchement.
5. **Origine du jeton** : `GitHubAuth.token` renvoie l'accès de la session s'il n'est pas échu, sinon `nil`. Le token manuel (`Feather.GitHub` / `token`) et ses fonctions sont retirés ; au lancement, la clé `token` est effacée du Keychain si elle existe.
6. **Client ID** : constante `GitHubOAuth.clientID` dans le code ; c'est un identifiant public, sans secret. L'owner le fournit après avoir enregistré l'app.
7. **Login affiché** : `GET https://api.github.com/user` juste après la connexion, gardé dans la session.
8. **Écran** : section « Compte GitHub » (Se connecter / Connecté en tant que … / Se déconnecter, lien vers `https://github.com/settings/apps/authorizations`) ; feuille de connexion avec le code en grand, « Copier et ouvrir GitHub », indicateur d'attente, Annuler . La section « Token d'accès personnel » et ses chaînes sont retirées.

## Risks / Trade-offs

- [La doc ne dit pas explicitement que les assets de release d'un dépôt privé sont lisibles avec la seule permission Contents: read] → vérification sur l'iPhone (tâche 5.1) ; si refusé, ajouter la permission manquante à l'app, sans changement de code.
- [L'utilisateur n'ouvre pas Feather pendant 6 mois] → le jeton de renouvellement expire, il se reconnecte.
- [Feather tué pendant un renouvellement, après l'envoi et avant l'écriture du nouveau jeton] → l'ancien jeton de renouvellement est invalidé et la session perdue : reconnexion requise. Rare, accepté.
- [GitHub annonce que les nouvelles GitHub Apps n'auront que des jetons à échéance à partir du 5 janvier 2027] → le renouvellement est prévu dès le départ.

## Migration Plan

Au premier lancement de cette version, le token collé est effacé : l'utilisateur se connecte une fois avec « Se connecter à GitHub ».
