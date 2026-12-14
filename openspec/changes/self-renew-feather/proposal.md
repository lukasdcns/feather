# Proposal

## Why

Avec un compte Apple gratuit, Feather expire au bout de 7 jours et il faut aujourd'hui le réinstaller depuis Xcode sur le Mac. Feather sait déjà obtenir un certificat avec l'identifiant Apple, signer une app et l'installer via LocalDevVPN : il peut donc se renouveler lui-même depuis l'iPhone, ce qui supprime la dépendance hebdomadaire au Mac.

## What Changes

- Afficher dans Réglages > Identifiant Apple la date d'expiration de Feather, lue dans son propre profil embarqué (`embedded.mobileprovision`).
- Ajouter un bouton « Renouveler Feather » qui :
  - met en paquet l'app Feather installée (copie de `Bundle.main.bundleURL`) ;
  - obtient un certificat et un profil neufs pour l'identifiant exact de Feather, **sans** ajouter le suffixe d'équipe appliqué aux autres apps ;
  - re-signe la copie et l'installe par-dessus Feather via la méthode d'installation IDevice (Feather est suspendu pendant l'installation).
- Refuser le renouvellement avec un message clair quand il ne peut pas réussir : pas connecté à l'identifiant Apple, méthode d'installation autre que IDevice, pairing file absent ou inadapté, Feather signé par une autre équipe que celle du compte.
- Programmer une notification locale de rappel 24 h avant l'expiration de Feather (soit au 6e jour), reprogrammée après chaque renouvellement réussi.
- Ouvrir l'écran de renouvellement quand l'utilisateur touche la notification.
- Hors périmètre : renouvellement en arrière-plan sans action de l'utilisateur, lien `feather://refresh` pour Raccourcis, renouvellement des autres apps signées.

## Capabilities

### New Capabilities
- `app-self-renewal` : Feather connaît sa propre date d'expiration, se re-signe avec l'identifiant Apple connecté, se réinstalle par-dessus lui-même sans perdre ses données et rappelle à l'utilisateur de le faire avant l'expiration.

### Modified Capabilities
<!-- Aucune : le projet n'a pas encore de spec. -->

## Impact

- Code :
  - `Feather/Backend/AppleAccount/` : nouveau service de renouvellement (expiration, paquet, provisioning sans suffixe, rappel) ; `AppleAccountManager.certificate(for:bundleIdentifier:appName:)` réutilisé avec l'identifiant de Feather.
  - `Feather/Views/Settings/Apple Account/AppleAccountView.swift` : section « Feather » (expiration + bouton).
  - Chaîne existante réutilisée : `SigningHandler` (via `FR.signPackageFile`), `ArchiveHandler`, `InstallationProxy.install(at:suspend:)`.
  - Point d'entrée de l'app : délégué de notifications pour ouvrir l'écran au toucher.
  - `Localizable.xcstrings` : chaînes FR.
- Permissions : autorisation de notifications demandée au premier renouvellement ou à l'activation du rappel.
- Compte Apple : aucun App ID supplémentaire (celui de Feather existe déjà dans l'équipe) ; Feather reste une seule app parmi les 3 autorisées.
- Dépendances : aucune nouvelle.
