# Design

## Context

- `NBFetchService` (package local NimbleKit) lit toutes les sources avec `URLSession.shared.dataTask(with: url)` : ajout (`SourcesAddView`, `FR.handleSource`), rafraîchissement (`SourcesViewModel`) et recherche de mises à jour (`UpdateManager`).
- `DownloadManager` télécharge les IPA avec `_session.downloadTask(with: url)` ; il est déjà le délégué de sa session. La reprise sans `resumeData` recrée la tâche depuis `originalRequest.url`. Le nom du fichier vient de `response.suggestedFilename`, sinon de `url.lastPathComponent`.
- `KeychainStore` existe déjà (service fixé à `Feather.AppleAccount`, `AfterFirstUnlockThisDeviceOnly`).
- Le projet n'a pas de cible de tests : vérification par compilation et sur l'iPhone.

## Goals / Non-Goals

**Goals:**
- Un seul point qui décide si une requête reçoit le token, utilisé par la lecture des sources et par les téléchargements.

**Non-Goals:**
- Authentifier les images (Nuke) : les icônes d'une source privée restent non chargées.
- Valider le token auprès de GitHub à l'enregistrement.

## Decisions

1. **`GitHubAuth.authorize(_ request: URLRequest) -> URLRequest`** dans `Feather/Backend/GitHub/`. Ajoute `Authorization: Bearer <token>` si le schéma est `https`, l'hôte est exactement `api.github.com` ou `raw.githubusercontent.com`, et un token existe. Pour `api.github.com` et un chemin `/repos/*/*/releases/assets/*`, ajoute aussi `Accept: application/octet-stream`. Liste d'hôtes fermée plutôt qu'un suffixe `github.com`, pour ne jamais envoyer le token aux hôtes de contenu utilisateur (`*.githubusercontent.com` autres que `raw`).
2. **Point d'extension dans NimbleKit** : `NBFetchService.requestModifier: ((URLRequest) -> URLRequest)?`, statique, appliqué avant `dataTask(with: request)`. Feather l'assigne à `GitHubAuth.authorize` au démarrage. Alternative écartée : faire dépendre NimbleKit de Feather (impossible) ou dupliquer le fetch dans Feather (trois appelants à modifier).
3. **DownloadManager** : `downloadTask(with: GitHubAuth.authorize(URLRequest(url:)))` à la création et à la reprise sans `resumeData`. Implémenter `urlSession(_:task:willPerformHTTPRedirection:newRequest:completionHandler:)` : passer la nouvelle requête par une fonction qui retire `Authorization`, puis la ré-autorise seulement si son hôte est dans la liste. Je ne sais pas si `URLSession` retire l'en-tête seul sur un changement d'hôte ; le faire explicitement évite la question, et le stockage signé refuse une requête qui porte deux authentifications.
4. **Nom du fichier** : pour un asset par l'API, `lastPathComponent` est l'identifiant numérique, sans `.ipa`. Le nom vient normalement du `Content-Disposition` du stockage signé ; en secours, ajouter `.ipa` quand le nom n'a pas d'extension et que la requête d'origine est un asset GitHub.
5. **Keychain** : ajouter un paramètre `service` à `KeychainStore` (défaut `Feather.AppleAccount`, appels existants inchangés) ; le token est rangé sous `Feather.GitHub` / `token`.
6. **Écran Réglages > GitHub** : champ sécurisé + Enregistrer, état « Token enregistré » / « Aucun token », bouton Supprimer, texte d'aide recommandant un token fine-grained en lecture seule (Contents: read) limité au dépôt.

## Risks / Trade-offs

- [Le token fuit si une source malveillante redirige vers un hôte tiers] → le token est retiré à chaque redirection et ré-ajouté seulement pour les deux hôtes GitHub.
- [`raw.githubusercontent.com` met le contenu en cache quelques minutes] → une nouvelle version peut apparaître avec quelques minutes de retard ; acceptable.
- [Token expiré ou révoqué] → la source échoue comme une source illisible ; l'utilisateur remplace le token dans Réglages.
- [Changements locaux non commités dans `AppleAccount/`] → travailler sur une branche dédiée après que l'owner les a commités ou mis de côté ; `KeychainStore` n'est touché que par l'ajout d'un paramètre par défaut.
