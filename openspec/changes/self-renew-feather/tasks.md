# Tasks

Vérification de compilation utilisée partout : `xcodebuild -project Feather.xcodeproj -scheme Feather -destination 'generic/platform=iOS' build` → BUILD SUCCEEDED. Le projet n'a pas de cible de tests : les comportements sont vérifiés sur l'iPhone.

## 1. Expiration de Feather

- [x] 1.1 Créer `Feather/Backend/AppleAccount/SelfRenewal.swift` (`@MainActor ObservableObject`) qui lit `embedded.mobileprovision` de `Bundle.main` avec `CertificateReader` et publie `expiration` et `teamID` (nil si absent) ; vérifier la compilation
- [ ] 1.2 Ajouter une section « Feather » dans `AppleAccountView` : date d'expiration, temps restant, « inconnue » si pas de profil ; vérifier sur l'iPhone que la date affichée correspond à l'installation Xcode (+7 jours)
- [ ] 1.3 Ajouter les chaînes FR dans `Localizable.xcstrings` (ajout en fin de fichier, sans tri) ; vérifier que l'écran s'affiche en français

## 2. Pré-vérifications

- [ ] 2.1 Implémenter dans `SelfRenewal` la vérification ordonnée : session connectée, méthode IDevice, `DevicePairing.problem`, équipe du profil embarqué égale à l'équipe sélectionnée, profil lisible ; chaque cas renvoie un message localisé ; vérifier sur l'iPhone le message « méthode IDevice requise » en passant la méthode d'installation sur Server
- [ ] 2.2 Désactiver le bouton quand l'expiration est inconnue ou qu'un renouvellement est en cours ; vérifier visuellement les deux états

## 3. Renouvellement

- [ ] 3.1 Extraire de `InstallPreviewView` la préparation du tunnel IDevice (check pairing, reset `isRestartInProgress`, `RemotePairingPort.apply()`) dans une fonction partagée et l'utiliser dans `InstallPreviewView` ; vérifier qu'une app quelconque s'installe toujours via LocalDevVPN
- [x] 3.2 Ajouter à `AppleAccountManager.certificate(for:bundleIdentifier:appName:)` un paramètre de validité minimale (24 h par défaut, 3 jours pour Feather) ; vérifier que la signature d'une autre app réutilise toujours son certificat existant
- [ ] 3.3 Copier `Bundle.main.bundleURL` dans `Imported/<uuid>/` et l'ajouter avec `Storage.shared.addImported` ; vérifier que l'entrée apparaît puis est supprimée en fin de renouvellement (réussite et échec)
- [ ] 3.4 Obtenir le certificat avec `Bundle.main.bundleIdentifier` sans suffixe d'équipe, signer via `FR.signPackageFile` avec `Options.defaultOptions` + `appIdentifier` + `signingOption = .default` ; vérifier que le paquet signé garde l'identifiant `thewonderofyou.Feather56ZNH2JAPK`
- [ ] 3.5 Archiver avec `ArchiveHandler` et installer avec `InstallationProxy.install(at:suspend: true)` ; publier l'étape en cours (certificat, signature, installation) dans l'écran ; vérifier que Feather passe en arrière-plan puis est remplacé
- [ ] 3.6 Afficher l'erreur au retour au premier plan si l'installation échoue (VPN coupé) ; vérifier en coupant LocalDevVPN que Feather reste utilisable et qu'un nouvel essai est possible

## 4. Rappel avant expiration

- [ ] 4.1 Programmer la notification `feather.selfRenewal.reminder` à expiration − 24 h (ou +60 s si déjà passé), à chaque lancement et après lecture d'une nouvelle expiration ; vérifier avec `UNUserNotificationCenter.getPendingNotificationRequests` dans le log que la date est correcte
- [ ] 4.2 Demander l'autorisation de notifications à la première ouverture de l'écran Identifiant Apple connecté ; afficher « rappel désactivé » si refusée ; vérifier les deux cas sur l'iPhone
- [ ] 4.3 Faire d'`AppDelegate` le délégué du centre de notifications et faire ouvrir l'écran Identifiant Apple (feuille modale) par `feather://apple-account` ; vérifier en ouvrant `feather://apple-account` depuis Safari puis en touchant une notification de test

## 5. Vérification bout en bout

- [ ] 5.1 Sur l'iPhone : installer cette version via Xcode, toucher « Renouveler Feather » avec LocalDevVPN connecté ; vérifier qu'une seule app Feather existe, que la session Apple, les certificats et la bibliothèque sont conservés, et que la nouvelle expiration est d'environ 7 jours
- [ ] 5.2 Vérifier sur developer.apple.com (ou via l'écran Certificats du compte) qu'aucun nouvel App ID n'a été créé

## Workflow follow-up

- Commiter avec l'identité lukasdcns, sans aucune mention d'outil d'assistance dans les messages ou le code.
- Archiver la change après validation sur l'iPhone.
