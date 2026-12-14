# Tasks

Vérification de compilation utilisée partout : `xcodebuild -project Feather.xcodeproj -scheme Feather -destination 'generic/platform=iOS' build` → BUILD SUCCEEDED. Le projet n'a pas de cible de tests : les comportements sont vérifiés sur l'iPhone.

## 1. Stockage sécurisé des certificats provisionnés

- [x] 1.1 Ajouter `FileManager.secureCertificates` (Application Support/Certificates) dans `Feather/Extensions/FileManager+documents.swift`, avec pose de `FileProtectionType.complete` sur le répertoire créé ; vérifier la compilation
- [x] 1.2 Modifier `Storage.getUuidDirectory(for:)` dans `Storage+Certificate.swift` pour chercher d'abord `secureCertificates(uuid)`, puis `certificates(uuid)` (legacy) ; vérifier la compilation
- [ ] 1.3 Changer `AppleAccountManager._importCertificate` pour écrire `certificate.p12` et `profile.mobileprovision` uniquement dans le répertoire sécurisé ; vérifier sur l'iPhone qu'après un provisioning le dossier `Documents/Certificates/` ne contient pas le nouveau certificat et que l'app Files ne le montre pas
- [ ] 1.4 Ajouter la migration au lancement : déplacer les répertoires des `CertificatePair` dont le nickname contient « (Apple ID) » de `Documents/Certificates/` vers le stockage sécurisé ; vérifier sur l'iPhone qu'un ancien certificat provisionné est déplacé et reste utilisable pour signer
- [ ] 1.5 Vérifier que la signature d'une app avec un certificat provisionné fonctionne (Zsign trouve le p12 via la double résolution) et que `feather://export-certificate` exporte toujours le certificat ; vérifier les deux sur l'iPhone

## 2. Vérification de l'annonce Bonjour du port RSD

- [x] 2.1 Dans `RemotePairingPort._Lookup`, ajouter un `DNSServiceGetAddrInfo` sur la cible SRV de chaque annonce résolue et ne retenir le port que si une adresse résolue == `HeartbeatManager.shared.ipAddress` ; vérifier la compilation
- [x] 2.2 Supprimer le repli `ports.values.first` sur les interfaces non vérifiées ; conserver la préférence loopback et le repli 49152 avec diagnostic quand aucune annonce n'est vérifiée ; vérifier la compilation
- [ ] 2.3 Mettre à jour le diagnostic (`bonjour: N annonce(s) vérifiée(s), ports […] / aucune annonce vérifiée, repli 49152`) et ses chaînes FR dans `Localizable.xcstrings` ; vérifier l'affichage en français
- [ ] 2.4 Vérifier sur l'iPhone (iOS 26, LocalDevVPN actif) qu'une installation IDevice fonctionne toujours et que le diagnostic indique le port vérifié ; vérifier en bloquant Local Network dans Réglages que l'installation échoue proprement avec le diagnostic « aucune annonce vérifiée »

## 3. Contrôle du tunnel contre le pairing file

- [x] 3.1 Dans `DevicePairing._withTunnel`, après le handshake, lire l'UDID via `rsd_get_uuid` et le comparer à l'UDID du pairing file (champ `UDID` du plist) ; en cas de différence, fermer le tunnel et retourner une erreur localisée ; vérifier la compilation
- [ ] 3.2 Ajouter la chaîne FR de l'erreur « l'appareil du tunnel ne correspond pas au pairing file » dans `Localizable.xcstrings` ; vérifier sur l'iPhone le message en français
- [ ] 3.3 Vérifier sur l'iPhone que le provisioning Apple ID (obtention certificat + profil) réussit toujours avec le contrôle UDID actif, et qu'une installation classique reste possible

## 4. Vérification d'ensemble

- [x] 4.1 Relancer la revue de sécurité sur le diff de ce change (`.sunfire`) et confirmer que CWE-552/CWE-312 sur le p12 provisionné et CWE-345 sur le port Bonjour ne sont plus rapportés ; joindre le rapport au change
- [x] 4.2 `openspec validate secure-appleid-provisioning --strict` passe sans erreur ni warning ; vérifier avec la commande
