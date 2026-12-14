# Revue de sécurité — secure-appleid-provisioning

- **Date :** 2026-12-14
- **Outil :** `/security-review` (Claude Code), à la place de Sunfire (indisponible dans la session)
- **Périmètre :** `upstream/main` → arbre de travail (y compris non commité / non suivi), hors `openspec/` et `.sunfire/`
- **Résultat :** aucune faille HIGH/MEDIUM avec une confiance ≥ 8

> Revue faite sur l'état des fichiers après des modifications externes de `DevicePairing.swift` (UDID lu via lockdown `UniqueDeviceID` au lieu de `rsd_get_uuid`) et `RemotePairingPort.swift` (annonce sur `lo0` acceptée sans vérification, adresses IPv4 propres de l'appareil acceptées en plus de 10.7.0.1).

## CWE-552 / CWE-312 — p12 provisionné exposé par le partage de fichiers : corrigé

- p12 et profil dans `Application Support/Certificates`, `FileProtectionType.complete` sur répertoire et fichiers (`FileManager+documents.swift`, `AppleAccountManager._importCertificate`).
- `Documents` seul est partagé (`UIFileSharingEnabled`) ; la sortie PlumeKit est dans `tmp/`, supprimée par `defer`.
- Migration au lancement des certificats « (Apple ID) » (`Storage.migrateProvisionedCertificates`) ; le reset vide aussi le stockage sécurisé.
- Limites non exploitables : un certificat provisionné renommé resterait dans `Documents` ; un fichier legacy reste exposé jusqu'au premier lancement après mise à jour.

## CWE-345 — port RSD pris d'une annonce Bonjour : partiellement corrigé, risque résiduel = déni de service

- Le contrôle par enregistrement A n'authentifie rien : un hôte du LAN peut répondre `evil.local = 10.7.0.1` en mDNS.
- Impact limité : l'hôte de connexion reste fixé à `HeartbeatManager.shared.ipAddress`, le tunnel est authentifié par les clés du pairing file, et le contrôle UDID refuse un autre appareil (avant install et dans `udid()`, sans repli sur le cache). Un port usurpé ne fait qu'échouer l'installation.
- Durcissement recommandé : corriger le commentaire d'en-tête de `RemotePairingPort.swift` qui surestime la garantie.

## Candidats écartés

- Usurpation de l'enregistrement A Bonjour : déni de service uniquement.
- UDID retenu à la première utilisation sans champ `UDID` : tunnel authentifié par les clés du pairing file.
- `userInfo["url"]` de notification : notification locale de l'app, pas de push distant.
- Lien `feather://apple-account` : ouvre une feuille ; schéma `feather://` hors périmètre.
- Session Apple ID en Keychain : `AfterFirstUnlockThisDeviceOnly`, pas de mot de passe stocké.
- Migration par nickname : au pire, déplacement vers le dossier mieux protégé.
- `SelfRenewal._importSelf` vers `Documents/Unsigned` : binaire public de l'app.
