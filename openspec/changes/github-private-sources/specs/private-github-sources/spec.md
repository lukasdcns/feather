# Spec Delta

## Purpose

Permettre à Feather de lire des sources AltStore et de télécharger des IPA hébergées dans un dépôt GitHub privé, avec un token gardé sur l'appareil et envoyé uniquement à GitHub.

## ADDED Requirements

### Requirement: Token GitHub gardé dans le Keychain
Feather SHALL permettre à l'utilisateur d'enregistrer, remplacer et supprimer un token GitHub depuis Réglages. Le token MUST être stocké dans le Keychain de l'appareil, non synchronisé, et MUST NOT être réaffiché en clair après l'enregistrement.

#### Scenario: Enregistrer un token
- **WHEN** l'utilisateur colle un token dans Réglages > GitHub et l'enregistre
- **THEN** l'écran indique qu'un token est enregistré, sans afficher sa valeur

#### Scenario: Supprimer le token
- **WHEN** l'utilisateur supprime le token
- **THEN** Feather ne joint plus aucun token aux requêtes et l'écran indique qu'aucun token n'est enregistré

#### Scenario: Token conservé après relance
- **WHEN** l'utilisateur quitte puis relance Feather
- **THEN** le token enregistré est toujours utilisé

### Requirement: Token envoyé uniquement à GitHub
Quand un token est enregistré, Feather SHALL le joindre aux requêtes HTTPS vers `api.github.com` et `raw.githubusercontent.com`. Feather MUST NOT le joindre à une requête vers un autre hôte, ni à une requête non HTTPS.

#### Scenario: Source d'un dépôt privé
- **WHEN** l'utilisateur ajoute une source dont l'URL est un fichier brut d'un dépôt privé (`https://raw.githubusercontent.com/...`) et qu'un token valide est enregistré
- **THEN** la source est ajoutée et ses apps sont listées

#### Scenario: Source d'un autre hôte
- **WHEN** Feather lit une source hébergée hors de GitHub
- **THEN** la requête ne contient pas le token

#### Scenario: Pas de token
- **WHEN** aucun token n'est enregistré et que l'utilisateur ajoute une source d'un dépôt privé
- **THEN** l'ajout échoue avec un message d'erreur, comme pour toute source illisible

### Requirement: Téléchargement d'une IPA privée
Feather SHALL télécharger une IPA dont l'URL est celle d'un asset de release GitHub par l'API (`https://api.github.com/repos/<owner>/<repo>/releases/assets/<id>`), en demandant le contenu binaire. Sur une redirection vers un hôte autre que ceux de la règle précédente, Feather MUST retirer le token de la requête redirigée.

#### Scenario: Installer une app d'une source privée
- **WHEN** l'utilisateur télécharge une app d'une source privée dont l'URL de téléchargement est un asset de release par l'API
- **THEN** l'IPA est téléchargée et importée dans la Bibliothèque comme toute autre app

#### Scenario: Redirection vers le stockage signé
- **WHEN** GitHub répond au téléchargement par une redirection vers son stockage signé
- **THEN** la requête redirigée ne contient pas le token et le téléchargement aboutit

#### Scenario: Mise à jour d'une app privée
- **WHEN** la source privée publie une version plus récente d'une app installée depuis elle et que l'utilisateur lance « Check for Updates » dans la Bibliothèque
- **THEN** la pastille de mise à jour apparaît et « Download Update » télécharge la nouvelle IPA
