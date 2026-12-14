# Proposal

## Why

Lire une source GitHub privée demande aujourd'hui de créer un token fine-grained sur github.com puis de le coller dans Réglages > GitHub (change `github-private-sources`). Une connexion « Se connecter à GitHub » évite de manipuler un token : l'utilisateur entre un code court sur github.com, et Feather obtient puis renouvelle seul un accès limité aux dépôts choisis, en lecture seule.

## What Changes

- Se connecter à GitHub avec le device flow d'une GitHub App enregistrée par l'owner (Contents en lecture seule, installée sur les seuls dépôts à lire) :
  - Feather affiche un code à 8 caractères, le copie et ouvre `https://github.com/login/device` ;
  - Feather attend l'autorisation en respectant l'intervalle imposé par GitHub, et s'arrête si l'utilisateur annule, refuse ou laisse le code expirer ;
  - une fois connecté, l'écran affiche le compte GitHub (login).
- Garder le jeton d'accès (8 h), le jeton de renouvellement (6 mois) et leurs échéances dans le Keychain, et renouveler l'accès avant son échéance, sans le secret de l'app (non requis pour un jeton issu du device flow).
- Demander de se reconnecter quand le renouvellement n'est plus possible (jeton de renouvellement expiré ou révoqué).
- Se déconnecter : effacer les jetons de l'appareil ; l'écran indique où révoquer l'autorisation sur github.com.
- **BREAKING** Retirer le token collé à la main : la connexion GitHub devient le seul moyen d'accès ; un token déjà enregistré est effacé au lancement.
- Inchangé : la règle d'hôtes (`api.github.com`, `raw.githubusercontent.com`, https) et le retrait du jeton sur les redirections.
- Hors périmètre : révoquer l'autorisation depuis Feather (demande le secret de l'app), plusieurs comptes, OAuth App classique (portée `repo` trop large).

## Capabilities

### New Capabilities
- `github-oauth-login` : connexion de Feather à GitHub par device flow, conservation et renouvellement de l'accès, déconnexion.

### Modified Capabilities
<!-- `private-github-sources` n'est pas encore archivée dans openspec/specs : son exigence « Token GitHub gardé dans le Keychain » (token collé) est remplacée par la connexion de cette change ; la règle d'hôtes et le téléchargement restent. À l'archivage, archiver `private-github-sources` d'abord, puis cette change, qui retire l'exigence du token collé. -->

## Impact

- Code :
  - Nouveau `Feather/Backend/GitHub/GitHubOAuth.swift` (device flow, renouvellement, session dans le Keychain).
  - `Feather/Backend/GitHub/GitHubAuth.swift` : le jeton envoyé vient de la session OAuth ; le token manuel est retiré.
  - `Feather/Views/Settings/GitHub/GitHubView.swift` : connexion, état connecté, déconnexion ; la section du token manuel disparaît.
  - Renouvellement déclenché au retour au premier plan et avant la recherche de mises à jour, l'ajout d'une source et le téléchargement d'une app.
  - `Localizable.xcstrings` : chaînes FR.
- GitHub : une GitHub App à enregistrer par l'owner (device flow activé, Contents: read, pas de webhook), installée sur `lukasdcns/chilliptv` ; son Client ID (public) est écrit dans le code.
- Dépendances : aucune nouvelle.
