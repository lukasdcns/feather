# Spec Delta

## Purpose

Permet à Feather, signé avec un compte Apple gratuit, de se renouveler lui-même depuis l'iPhone avant son expiration à 7 jours, sans repasser par un Mac.

## ADDED Requirements

### Requirement: Affichage de l'expiration de Feather
Feather SHALL afficher dans l'écran Identifiant Apple la date d'expiration de sa propre signature, lue dans son profil embarqué, et le temps restant.

#### Scenario: Profil embarqué présent
- **WHEN** l'utilisateur ouvre Réglages > Identifiant Apple et que Feather contient un profil embarqué
- **THEN** l'écran affiche la date d'expiration et le nombre de jours et d'heures restants

#### Scenario: Profil embarqué absent
- **WHEN** Feather ne contient pas de profil embarqué (par exemple installé par une autre méthode)
- **THEN** l'écran indique que la date d'expiration est inconnue et le bouton de renouvellement est désactivé

### Requirement: Renouvellement à la demande
Feather SHALL proposer un bouton « Renouveler Feather » qui obtient un certificat et un profil neufs auprès d'Apple, re-signe une copie de l'app installée et l'installe par-dessus Feather.

#### Scenario: Renouvellement réussi
- **WHEN** l'utilisateur, connecté à son identifiant Apple, avec LocalDevVPN connecté et la méthode d'installation IDevice, touche « Renouveler Feather »
- **THEN** Feather est réinstallé avec une nouvelle date d'expiration d'environ 7 jours

#### Scenario: Progression visible
- **WHEN** le renouvellement est en cours
- **THEN** l'écran affiche l'étape en cours (certificat, signature, installation) et le bouton ne peut pas être touché une seconde fois

### Requirement: Conservation de l'identité de Feather
Le renouvellement MUST conserver l'identifiant de bundle exact de Feather installé, sans ajouter le suffixe d'équipe appliqué aux autres apps, afin de remplacer l'app existante au lieu d'en installer une seconde.

#### Scenario: Données conservées
- **WHEN** le renouvellement réussit
- **THEN** une seule app Feather est présente sur l'appareil, et la session Apple, les certificats importés et la bibliothèque d'apps sont toujours là

#### Scenario: Pas de place supplémentaire
- **WHEN** le renouvellement réussit
- **THEN** aucun nouvel App ID n'est enregistré dans l'équipe et Feather compte toujours pour une seule des 3 apps autorisées

### Requirement: Refus explicite quand le renouvellement ne peut pas réussir
Feather MUST vérifier les conditions du renouvellement avant de contacter Apple et MUST afficher un message expliquant la cause et l'action à faire quand une condition manque.

#### Scenario: Non connecté
- **WHEN** l'utilisateur touche « Renouveler Feather » sans être connecté à un identifiant Apple
- **THEN** Feather affiche qu'il faut se connecter d'abord et ne contacte pas Apple

#### Scenario: Mauvaise méthode d'installation
- **WHEN** la méthode d'installation choisie n'est pas IDevice
- **THEN** Feather explique que le renouvellement exige la méthode IDevice et LocalDevVPN

#### Scenario: Pairing file absent ou inadapté
- **WHEN** aucun pairing file adapté à l'appareil n'est importé
- **THEN** Feather affiche le même message que pour l'installation d'une app et ne lance pas la signature

#### Scenario: Équipe différente
- **WHEN** Feather installé a été signé par une équipe différente de celle sélectionnée dans le compte
- **THEN** Feather explique qu'il faut sélectionner cette équipe, sinon l'identifiant de Feather ne peut pas être réutilisé

### Requirement: Échec sans dommage
Un renouvellement qui échoue MUST laisser la version installée de Feather intacte et utilisable jusqu'à son expiration.

#### Scenario: Échec de l'installation
- **WHEN** la signature réussit mais l'installation échoue (VPN coupé, appareil verrouillé)
- **THEN** Feather reste ouvert dans sa version précédente et affiche la cause, et un nouvel essai est possible

### Requirement: Rappel avant expiration
Feather SHALL programmer une notification locale 24 heures avant l'expiration de sa signature et SHALL la reprogrammer après chaque renouvellement réussi.

#### Scenario: Rappel programmé
- **WHEN** l'utilisateur a autorisé les notifications et que Feather connaît sa date d'expiration
- **THEN** une notification « Feather expire demain » est programmée 24 heures avant cette date

#### Scenario: Expiration à moins de 24 heures
- **WHEN** l'expiration est dans moins de 24 heures au moment de programmer le rappel
- **THEN** la notification est programmée une minute plus tard au lieu d'une date passée

#### Scenario: Toucher la notification
- **WHEN** l'utilisateur touche la notification de rappel
- **THEN** Feather s'ouvre sur l'écran Identifiant Apple, prêt à renouveler

#### Scenario: Notifications refusées
- **WHEN** l'utilisateur a refusé les notifications
- **THEN** l'écran Identifiant Apple indique que le rappel est désactivé, sans bloquer le renouvellement
