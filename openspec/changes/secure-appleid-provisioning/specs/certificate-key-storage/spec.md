# Spec Delta

## Purpose

Protège les certificats et clés de signature obtenus automatiquement via l'identifiant Apple : ils ne doivent jamais se retrouver lisibles depuis l'extérieur de l'app (partage de fichiers USB/Files), tout en restant utilisables par la chaîne de signature.

## ADDED Requirements

### Requirement: Stockage hors de la zone partagée
Lorsqu'un certificat est provisionné via l'identifiant Apple, Feather SHALL stocker le répertoire du certificat (`certificate.p12`, `profile.mobileprovision`) dans Application Support, hors du répertoire `Documents` exposé par `UIFileSharingEnabled`, et SHALL appliquer la protection de fichier `.complete` à ce répertoire.

#### Scenario: Provisionnement d'un certificat
- **WHEN** Feather importe un certificat provisionné via l'identifiant Apple
- **THEN** les fichiers du certificat existent sous Application Support et n'existent pas sous `Documents/Certificates/`

#### Scenario: Protection au repos
- **WHEN** le répertoire du certificat provisionné est créé
- **THEN** ses fichiers ont l'attribut de protection de données `complete` (lisibles uniquement appareil déverrouillé)

### Requirement: Résolution des deux emplacements
Feather SHALL résoudre le répertoire d'un certificat en cherchant d'abord dans le stockage sécurisé (Application Support), puis dans l'ancien emplacement `Documents/Certificates/`, afin que les certificats provisionnés et importés restent utilisables.

#### Scenario: Certificat provisionné
- **WHEN** la chaîne de signature demande le p12 d'un certificat provisionné
- **THEN** le fichier est trouvé dans Application Support

#### Scenario: Certificat importé historique
- **WHEN** la chaîne de signature demande le p12 d'un certificat importé avant ce change et présent dans `Documents/Certificates/`
- **THEN** le fichier est trouvé dans l'ancien emplacement

### Requirement: Migration des certificats provisionnés existants
Au lancement, Feather SHALL déplacer vers le stockage sécurisé les certificats provisionnés encore présents dans `Documents/Certificates/` (identifiés par leur préfixe de nommage « (Apple ID) »), sans toucher aux certificats importés manuellement.

#### Scenario: Migration au lancement
- **WHEN** Feather démarre et qu'un certificat « (Apple ID) » existe dans `Documents/Certificates/`
- **THEN** son répertoire est déplacé sous Application Support et supprimé de `Documents/Certificates/`

#### Scenario: Certificats importés inchangés
- **WHEN** Feather démarre et que seuls des certificats importés manuellement existent dans `Documents/Certificates/`
- **THEN** aucun fichier n'est déplacé

### Requirement: Clé privée jamais en clair dans une zone partagée
Feather SHALL NOT écrire de clé privée de signature (p12) dans un répertoire exposé par le partage de fichiers ou accessible à d'autres apps.

#### Scenario: Export du p12 provisionné
- **WHEN** l'utilisateur exporte un certificat provisionné via `feather://export-certificate`
- **THEN** l'export reste possible (lecture via la résolution d'emplacement) mais le fichier source n'est pas dans `Documents`

#### Scenario: Partage de fichiers actif
- **WHEN** `UIFileSharingEnabled` est actif et qu'un certificat a été provisionné
- **THEN** le dossier partagé `Documents` de Feather ne contient aucun p12 provisionné
