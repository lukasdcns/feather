# Design

## Context

Voir proposal.md (Why) pour la motivation et les deux specs delta (`certificate-key-storage`, `rsd-port-discovery`) pour le comportement attendu.

État actuel observé dans le code :

- `AppleAccountManager._importCertificate` copie `certificate.p12` (exporté **sans mot de passe** par PlumeKit) et `profile.mobileprovision` dans `FileManager.default.certificates(uuid)` = `Documents/Certificates/<uuid>/`. `Info.plist` a `UIFileSharingEnabled=true` : ce dossier est donc lisible depuis l'app Files et en USB.
- Au rev épinglé de `plume_core` (`2ba32ea…`), `create_pkcs12(data, is_export)` ne met aucun mot de passe quand `is_export` est vrai (« when exporting the user has no idea what the password is, just dont set one »). Poser un mot de passe sur le p12 exigerait de forker/épingler un autre rev de plume_core : hors périmètre de ce change.
- `Storage.getUuidDirectory(for:)` = `FileManager.default.certificates(uuid)` ; `getFile(.certificate/.provision, from:)` sert la signature (Zsign), la révocation et l'export `feather://export-certificate`.
- `RemotePairingPort.apply()` browse `_remotepairing._tcp` sur **toutes** les interfaces, retient le premier port résolu (`ports.values.first` en repli), et écrit `HeartbeatManager.shared.port_rsd`. `HeartbeatManager.ipAddress` est fixé à `10.7.0.1` (peer VPN LocalDevVPN).
- `DevicePairing._withTunnel` ouvre le tunnel vers `ipAddress:port_rsd` avec le pairing file ; le handshake RSD authentifie le peer, et `rsd_get_uuid` permet de lire l'UDID du téléphone.

## Goals / Non-Goals

**Goals:**
- Plus aucune clé privée provisionnée dans `Documents` (zone partagée) ; stockage au repos protégé.
- Le port RSD retenu provient d'une annonce vérifiée contre l'adresse du peer VPN ; le tunnel est contrôlé contre le pairing file.
- Aucun changement de comportement pour les certificats importés manuellement ni pour l'installation d'apps quelconques quand Bonjour répond normalement.

**Non-Goals:**
- Changer l'emplacement des certificats importés manuellement (ils ont un mot de passe ; déplacer `Documents` casserait l Habitude Files de l'utilisateur).
- Mettre un mot de passe sur le p12 provisionné (impossible sans changer le rev de plume_core) : la protection repose sur la protection de fichier + la non-exposition.
- Le schéma `feather://` non authentifié et les forks de sous-modules (findings pré-existants/low, piste séparée).

## Decisions

### 1. Stockage sécurisé dans Application Support, double résolution
Nouveau helper `FileManager.secureCertificates` = `Application Support/Certificates`, avec `FileProtectionType.complete` posé sur le répertoire et les fichiers écrits. `Storage.getUuidDirectory(for:)` essaie d'abord le répertoire sécurisé, puis `Documents/Certificates/<uuid>` (ordre: sécurisé d'abord pour les nouveaux, legacy pour les anciens). `_importCertificate` écrit désormais uniquement dans le sécurisé.
- Alternative : tout déplacer dans Application Support. Rejetée : les certificats importés sont volontairement dans `Documents` pour que l'utilisateur les retrouve dans Files et que `feather://export-certificate` reste prévisible.
- Alternative : chiffrer le p12 avec un mot de passe. Rejetée : impossible au rev épinglé de plume_core (voir Context) sans fork ; la protection de fichier iOS + la sortie de la zone partagée couvrent le risque (clé lisible uniquement appareil déverrouillé, jamais via Files/USB).

### 2. Migration au lancement, ciblée sur les certificats provisionnés
Les certificats provisionnés portent le suffixe « (Apple ID) » dans leur nickname. Au lancement, Feather déplace vers le stockage sécurisé uniquement les répertoires dont le `CertificatePair.nickname` contient « (Apple ID) » ; les autres restent en place.
- Alternative : migrer tous les certificats. Rejetée : change le comportement historique des certificats importés.

### 3. Vérification de l'annonce Bonjour par la cible SRV
Dans `_Lookup`, après `DNSServiceResolve`, faire un `DNSServiceGetAddrInfo` sur le `target` SRV et n'accepter le port que si une adresse résolue est égale à `HeartbeatManager.shared.ipAddress` (10.7.0.1). Supprimer le repli `ports.values.first` sur les autres interfaces ; conserver la préférence loopback et, si rien n'est vérifié, le port 49152 avec diagnostic explicite.
- Alternative : se fier au handshake RSD pour tout rejeter. Insuffisant seul : un port usurpé vers un mauvais port de l'appareil fait échouer le handshake sans dire pourquoi, et un port usurpé peut viser un autre service de l'appareil.
- Le handshake RSD authentifie déjà cryptographiquement le peer via le pairing file, donc le risque résiduel était surtout déni/redirection ; la vérification SRV le ferme.

### 4. Contrôle UDID du tunnel contre le pairing file
Dans `DevicePairing`, après `tunnel_create_rppairing` + handshake, appeler `rsd_get_uuid` et comparer à l'UDID du pairing file (champ `UDID` du plist, ou valeur en cache `_udidKey`). En cas de différence : fermer le tunnel et retourner une erreur localisée avant tout appel Apple.
- Alternative : ne vérifier que lors du provisioning. Rejetée : la vérification est gratuite (un aller-retour RSD) et couvre aussi `prepareInstall`.

## Risks / Trade-offs

- [Risque] `DNSServiceGetAddrInfo` sur la cible SRV peut échouer si le VPN ne résout pas encore le nom au moment du browse → Mitigation : réessayer la résolution pendant le délai de découverte (4 s) avant de conclure à l'absence d'annonce vérifiée ; le port 49152 reste le repli.
- [Risque] Certains appareils iOS 26 annoncent le service sur une interface dont la cible SRV ne vaut pas 10.7.0.1 (NAT VPN) → Mitigation : si aucune annonce n'est vérifiée mais qu'une annonce existe, on conserve 49152 + diagnostic, et le contrôle UDID du tunnel reste la dernière ligne de défense.
- [Trade-off] Les certificats provisionnés ne sont plus visibles dans Files : accepté, c'est le but (l'export reste possible via `feather://export-certificate`).

## Migration Plan

- Au lancement de la nouvelle version, migration des répertoires « (Apple ID) » de `Documents/Certificates/` vers Application Support (décision 2). Pas de réinstallation nécessaire ; les sessions Keychain et l'état anisette ne bougent pas.
- Rollback : revenir à l'ancien `getUuidDirectory` (un seul emplacement) ; aucun format de données n'est changé.

## Open Questions

- Aucun bloquant : le support d'un mot de passe p12 par un prochain rev de plume_core reste une amélioration possible, sans impact sur ces specs.
