# Proposal

## Why

La revue de sécurité du diff `upstream/main..main` (change `self-renew-feather` et PlumeKit) a trouvé deux problèmes medium introduits par le nouveau chemin de provisioning Apple ID : la clé de signature provisionnée est un p12 **sans mot de passe** copié dans `Documents/Certificates/`, exposé via `UIFileSharingEnabled` (CWE-552/CWE-312), et le port RSD du tunnel est pris d'une **annonce Bonjour non vérifiée** (`_remotepairing._tcp`, n'importe quel hôte du LAN peut l'annoncer, CWE-345). Il faut corriger ces deux failles avant que le renouvellement automatique ne soit archivé.

## What Changes

- Les certificats provisionnés via l'identifiant Apple ne sont **plus copiés dans `Documents/Certificates/`** (exposé au partage de fichiers) : ils sont stockés dans Application Support, hors de toute zone partagée, avec la protection de fichier `.complete`.
- Le répertoire de stockage des certificats sait résoudre les deux emplacements (sécurisé d'abord, `Documents` pour les certificats importés historiques), donc signature, révocation et export `feather://export-certificate` continuent de fonctionner pour les deux provenances.
- La découverte du port RSD n'accepte qu'une annonce Bonjour **vérifiée** : la cible SRV doit résoudre vers l'adresse du peer VPN (`HeartbeatManager.shared.ipAddress`, 10.7.0.1) ; sinon l'annonce est ignorée et le port de repli (49152) est conservé avec un diagnostic. Le repli « premier port trouvé sur n'importe quelle interface » est supprimé.
- Après ouverture du tunnel RSD, l'UDID lu dans le handshake (`rsd_get_uuid`) est comparé à l'UDID du pairing file avant d'utiliser le tunnel pour le provisioning.
- Hors périmètre : les certificats importés manuellement dans `Documents/Certificates/` (comportement historique, eux ont un mot de passe), le schéma `feather://` non authentifié (pré-existant, hors diff), les forks de sous-modules et le checksum du binaire PlumeFFI (low, piste séparée).

## Capabilities

### New Capabilities
- `certificate-key-storage` : les certificats et clés de signature provisionnés automatiquement sont stockés chiffrés au repos, hors de toute zone exposée par le partage de fichiers, tout en restant utilisables par la chaîne de signature.
- `rsd-port-discovery` : le port du service de remote pairing utilisé pour le tunnel provient d'une annonce Bonjour vérifiée contre l'adresse du peer VPN, et le tunnel est contrôlé contre le pairing file avant usage.

### Modified Capabilities
<!-- Aucune : le projet n'a pas encore de spec principale (openspec/specs/ est vide). -->

## Impact

- Code :
  - `Feather/Backend/AppleAccount/AppleAccountManager.swift` : `_importCertificate` écrit dans le nouveau répertoire sécurisé au lieu de `Documents/Certificates/`.
  - `Feather/Extensions/FileManager+documents.swift` : nouveau helper de répertoire sécurisé (Application Support) avec `FileProtectionType.complete`.
  - `Feather/Backend/Storage/Storage+Certificate.swift` : `getUuidDirectory(for:)` résout d'abord le répertoire sécurisé, puis l'ancien.
  - `Feather/Backend/AppleAccount/RemotePairingPort.swift` : filtrage des annonces (cible SRV == adresse VPN), suppression du repli « première interface », diagnostic conservé.
  - `Feather/Backend/AppleAccount/DevicePairing.swift` : vérification de l'UDID du handshake RSD contre le pairing file.
- Permissions : aucune nouvelle (Local Network déjà déclaré via `NSBonjourServices`).
- Données : les certificats provisionnés existants dans `Documents/Certificates/` sont migrés vers le répertoire sécurisé au prochain lancement (ou recréés au prochain provisioning).
- Dépendances : aucune nouvelle (pas de changement de PlumeKit/rust : au rev épinglé, `create_pkcs12` ne sait pas mettre de mot de passe en mode export).
- `Localizable.xcstrings` : chaînes FR des nouveaux diagnostics.
