# Tasks

Vérification de compilation utilisée partout : `xcodebuild -project Feather.xcodeproj -scheme Feather -destination 'generic/platform=iOS' build` → BUILD SUCCEEDED. Le projet n'a pas de cible de tests : les comportements sont vérifiés sur l'iPhone, avec la source privée de chilliptv (change `feather-source` du dépôt chilliptv).

## 1. Token

- [ ] 1.1 Ajouter un paramètre `service` (défaut `Feather.AppleAccount`) à `KeychainStore` ; vérifier la compilation et que la session Identifiant Apple est toujours restaurée au lancement
- [ ] 1.2 Créer `Feather/Backend/GitHub/GitHubAuth.swift` : lecture, enregistrement, suppression du token (service `Feather.GitHub`) et `authorize(_:)` selon la règle d'hôtes du design ; vérifier la compilation
- [ ] 1.3 Créer l'écran Réglages > GitHub (champ sécurisé, état, Supprimer, aide) et son entrée dans `SettingsView`, chaînes FR dans `Localizable.xcstrings` ; vérifier sur l'iPhone l'enregistrement, la suppression et la conservation après relance

## 2. Lecture des sources

- [ ] 2.1 Ajouter `NBFetchService.requestModifier` et l'appliquer avant `dataTask` ; l'assigner à `GitHubAuth.authorize` au démarrage de Feather ; vérifier la compilation
- [ ] 2.2 Vérifier sur l'iPhone qu'une source publique s'ajoute toujours, que la source privée de chilliptv s'ajoute avec un token et échoue sans token

## 3. Téléchargement des IPA

- [ ] 3.1 Créer et reprendre les téléchargements avec une requête autorisée dans `DownloadManager` ; vérifier la compilation
- [ ] 3.2 Implémenter le délégué de redirection qui retire puis ré-autorise selon l'hôte ; vérifier en journalisant (sans la valeur) la présence de l'en-tête sur la requête redirigée : absent vers le stockage signé
- [ ] 3.3 Ajouter le secours `.ipa` au nom de fichier pour un asset GitHub ; vérifier sur l'iPhone que l'IPA de chilliptv s'importe dans la Bibliothèque

## 4. Bout en bout

- [ ] 4.1 Sur l'iPhone : installer chilliptv depuis la source privée, publier une version plus récente côté chilliptv, lancer « Check for Updates » ; vérifier la pastille puis « Download Update », signature et installation de la nouvelle version

## Workflow follow-up

- Travailler sur une branche dédiée, après que les changements en cours dans `Feather/Backend/AppleAccount/` ont été commités ou mis de côté par l'owner.
- Commiter avec l'identité lukasdcns, sans aucune mention d'outil d'assistance dans les messages ou le code.
- Archiver la change après validation sur l'iPhone.
