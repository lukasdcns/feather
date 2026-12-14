# Proposal

## Why

Les sources AltStore et les IPA d'un dépôt GitHub privé ne sont pas lisibles par Feather : il les télécharge sans authentification. Pour publier ses propres apps (dont les IPA contiennent des secrets) dans une source privée et recevoir leurs mises à jour dans la Bibliothèque, Feather doit pouvoir s'authentifier auprès de GitHub.

## What Changes

- Ajouter dans Réglages un écran « GitHub » pour saisir, remplacer ou supprimer un token d'accès personnel ; le token est gardé dans le Keychain de l'appareil, jamais affiché en clair après l'enregistrement.
- Joindre ce token aux requêtes vers les hôtes de GitHub qui servent le contenu privé (`api.github.com`, `raw.githubusercontent.com`), et à aucun autre hôte :
  - lecture d'une source (ajout, rafraîchissement, recherche de mises à jour) ;
  - téléchargement d'une IPA depuis la source (installation et « Download Update »).
- Télécharger un asset de release privé par son URL d'API (`/repos/<owner>/<repo>/releases/assets/<id>`), et retirer le token sur la redirection vers le stockage signé de GitHub.
- Hors périmètre : installation automatique des mises à jour sans action de l'utilisateur, chargement authentifié des icônes de la source (l'icône d'une app privée peut ne pas s'afficher dans la liste de la source), plusieurs tokens, autres hébergeurs que GitHub.

## Capabilities

### New Capabilities
- `private-github-sources` : Feather lit les sources et télécharge les IPA hébergées dans un dépôt GitHub privé avec un token gardé dans le Keychain, sans jamais l'envoyer à un autre hôte.

### Modified Capabilities
<!-- Aucune : le projet n'a pas encore de spec. -->

## Impact

- Code :
  - `NimbleKit/Sources/NimbleJSON/NBFetchService.swift` : point d'extension pour modifier la requête avant envoi (aujourd'hui `dataTask(with: url)` sans en-tête).
  - `Feather/Backend/Observable/DownloadManager.swift` : requête autorisée pour la création et la reprise d'un téléchargement ; délégué de redirection qui retire le token.
  - `Feather/Backend/AppleAccount/KeychainStore.swift` : service Keychain paramétrable (aujourd'hui fixé à `Feather.AppleAccount`).
  - Nouveau `Feather/Backend/GitHub/` (token + règle d'autorisation par hôte) et nouvel écran `Feather/Views/Settings/GitHub/`.
  - `Localizable.xcstrings` : chaînes FR.
- Dépendances : aucune nouvelle.
- Sécurité : le token donne accès au dépôt qu'il couvre ; il est recommandé de créer un token fine-grained, en lecture seule (Contents: read), limité à ce dépôt.
