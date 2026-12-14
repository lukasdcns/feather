# Design

## Context

Voir proposal.md (Why) pour la motivation et specs/app-self-renewal/spec.md pour le comportement attendu.

État actuel observé dans le code :

- `AppleAccountManager.certificate(for:bundleIdentifier:appName:)` obtient un certificat et un profil pour un identifiant donné, les importe dans le stockage des certificats et réutilise un certificat qui a encore plus de 24 h. Il a besoin d'un `AppInfoPresentable` présent dans le stockage (il lit l'exécutable pour les capacités de l'App ID).
- `SigningHandler` (via `FR.signPackageFile`) copie une app du stockage (`Storage.shared.getAppDirectory(for:)`), applique les `Options`, signe avec Zsign et ajoute le résultat aux apps signées.
- `InstallPreviewView` en méthode IDevice : vérifie `DevicePairing.problem`, remet `isRestartInProgress` à false, applique `RemotePairingPort.apply()`, puis `InstallationProxy.install(at:suspend:)`. Avec `suspend: true`, Feather passe en arrière-plan juste avant que l'installation ne le remplace. La méthode Server refuse de mettre à jour Feather lui-même.
- Feather installé par Xcode : identifiant `thewonderofyou.Feather56ZNH2JAPK`, équipe `56ZNH2JAPK`, entitlements limités à `application-identifier`, `team-identifier`, `get-task-allow`, aucune extension (`PlugIns` absent). Son App ID existe déjà dans l'équipe.
- `CertificateReader` décode un `.mobileprovision` (date d'expiration, équipe) à partir d'une URL de fichier.
- Aucune notification locale n'existe encore ; `AppDelegate` existe et `FeatherApp` gère déjà `onOpenURL` (schéma `feather`).

## Goals / Non-Goals

**Goals:**
- Réutiliser la chaîne existante provisioning → signature → installation IDevice, sans nouveau code de signature.
- Ne rien changer au comportement des autres apps (suffixe d'équipe, retrait des extensions).

**Non-Goals:**
- Renouvellement sans action de l'utilisateur (tâche de fond, Raccourcis).
- Support de Mac Catalyst (le code Apple ID y est déjà exclu).
- Gestion de plusieurs appareils.

## Decisions

### 1. Un service dédié `SelfRenewal` dans `Backend/AppleAccount`
Un `@MainActor final class SelfRenewal: ObservableObject` publie l'expiration, l'étape en cours et la dernière erreur, et expose `renew()`. L'écran Identifiant Apple l'observe.
- Alternative : tout mettre dans `AppleAccountManager`. Rejetée : ce fichier gère déjà session, équipes et certificats ; le renouvellement a son propre état de progression.

### 2. Mise en paquet par copie directe du bundle dans le stockage « Imported »
`renew()` copie `Bundle.main.bundleURL` dans un nouveau dossier `Imported/<uuid>/Feather.app` et l'ajoute avec `Storage.shared.addImported`, ce qui donne l'`AppInfoPresentable` attendu par `certificate(for:…)` et `SigningHandler`. Les entrées importée et signée sont supprimées à la fin, réussite ou échec, pour ne pas encombrer la bibliothèque.
- Alternative : zipper le bundle en IPA puis passer par `FR.handlePackageFile`. Rejetée : zip + dézip d'environ 100 Mo pour rien.
- Alternative : signer directement avec Zsign hors stockage. Rejetée : dupliquerait `SigningHandler`.

### 3. Identifiant inchangé, options de signature neutres
Le renouvellement appelle `certificate(for:bundleIdentifier:appName:)` avec `Bundle.main.bundleIdentifier` tel quel (pas `bundleIdentifier(for:)`), et signe avec `Options.defaultOptions` modifiées seulement par `appIdentifier = Bundle.main.bundleIdentifier` et `signingOption = .default`. Les réglages de signature de l'utilisateur (tweaks, PPQ, suppression de fichiers, renommage) ne sont pas appliqués à Feather.
- Raison : même identifiant = même app pour iOS (données, Keychain, groupe), même App ID côté Apple.
- Alternative : options de l'utilisateur. Rejetée : un tweak ou la protection PPQ changerait l'identifiant ou casserait Feather.

### 4. Pré-vérifications avant tout appel réseau
Dans l'ordre : session Apple connectée ; méthode d'installation `== 1` (IDevice) ; `DevicePairing.problem == nil` ; équipe du profil embarqué `==` équipe sélectionnée ; profil embarqué lisible. Chaque échec produit un message localisé (spec « Refus explicite »).

### 5. Expiration lue depuis `embedded.mobileprovision` du bundle courant
`CertificateReader(Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"))` fournit date et équipe. Relue à chaque lancement et à chaque retour au premier plan : après un renouvellement, Feather est relancé et lit le nouveau profil.

### 6. Installation : même séquence que `InstallPreviewView`
`ArchiveHandler.move()` + `archive()` sur l'app signée, puis reset de `isRestartInProgress`, `RemotePairingPort.apply()`, `InstallationProxy.install(at:suspend: true)`. La séquence de préparation du tunnel est extraite dans une fonction partagée pour ne pas la recopier.
- Comme Feather est suspendu puis remplacé, l'étape « terminé » n'est pas observable dans le même processus : le succès est constaté au relancement (nouvelle date d'expiration).

### 7. Rappel par `UNUserNotificationCenter`
Une seule requête d'identifiant fixe `feather.selfRenewal.reminder`, avec `UNCalendarNotificationTrigger` à `expiration − 24 h` (ou `now + 60 s` si déjà passé). Reprogrammée à chaque lancement avec l'expiration lue (couvre aussi une réinstallation via Xcode). Autorisation demandée la première fois que l'utilisateur ouvre l'écran Identifiant Apple connecté.
- Au toucher : `AppDelegate` devient délégué du centre de notifications et ouvre `feather://apple-account`. Le `onOpenURL` existant présente alors l'écran Identifiant Apple dans une feuille modale.
  - Alternative : sélectionner l'onglet Réglages puis pousser l'écran. Rejetée : les onglets sont personnalisables (Réglages peut être absent de la barre) et la pile de navigation n'est pas pilotable de l'extérieur sans refonte.

## Risks / Trade-offs

- [Feather expiré avant le renouvellement] → il ne s'ouvre plus ; seul Xcode peut le réinstaller. Mitigation : rappel 24 h avant, temps restant visible dans l'écran.
- [Le bundle en cours d'exécution change pendant la copie] → non : le bundle installé est en lecture seule tant que l'app tourne. La copie se fait avant toute installation.
- [Build Debug installée par Xcode] → contient `Feather.debug.dylib` et `__preview.dylib` ; Zsign les signe comme les autres dylibs. À vérifier lors du test réel.
- [L'installation échoue après la suspension] → Feather revient au premier plan dans son ancienne version, toujours valide ; l'erreur est affichée au retour. Un nouvel essai est possible.
- [Certificat réutilisé avec plus de 24 h restantes] → le profil réutilisé expire en même temps que le certificat, donc un renouvellement à J+6 pourrait ne rien prolonger. Mitigation : pour Feather, demander un profil neuf quand il reste moins de 3 jours au certificat stocké.
- [Limite de certificats (7460)] → même traitement que pour les autres apps : message listant les certificats et révocation possible depuis l'écran Certificats du compte.

## Migration Plan

Aucune migration de données. Le premier Feather qui contient ce code doit encore être installé via Xcode ; ensuite il se renouvelle seul. Retour arrière : réinstaller une version sans ce code via Xcode.

## Open Questions

- Le lien `feather://apple-account` doit-il aussi servir à une future automatisation Raccourcis (`feather://refresh`) ? Sans effet sur cette change.
