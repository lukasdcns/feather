# Design

## Context

Voir proposal.md, section Why, pour la motivation.

État actuel :
- `AppleAccountManager` (singleton `@MainActor`) garde **une seule** session : `email`, `teamID` et `teamName` dans UserDefaults, la session (`adsid`, `token`) dans le Keychain sous la clé `session`, et un seul `PlumeClient` en cache.
- `certificates` est une table `[bundleID: certUUID]`. Le bundle ID est suffixé par le teamID (`bundleIdentifier(for:)`), donc implicitement propre à un compte.
- `SigningView` affiche un toggle « Sign with Apple ID » et l'email du compte. `SelfRenewal.blocker()` exige `teamID == account.teamID`.
- PlumeKit : la clé de signature est rangée par équipe (`<config_dir>/keys/<team_id>/key.pem` dans plume_core) et l'état anisette est propre à l'appareil, pas au compte. Un seul `config_dir` peut donc servir à tous les comptes.
- La limite de certificats est déjà remontée de façon structurée (`certificate_limit:` → `AppleAccountError.certificateLimit`). La limite d'App IDs, elle, arrive aujourd'hui comme une erreur texte générique.

## Goals / Non-Goals

**Goals:**
- Un modèle de données multi-compte, avec une migration transparente depuis le compte unique.
- Reconnaître de façon fiable les erreurs de limite (App ID, certificat) pour décider du repli.
- Garder la chaîne de signature existante (`CertificatePair`, `FR.signPackageFile`) inchangée : seul le choix du compte en amont change.

**Non-Goals:**
- Se connecter à plusieurs comptes en parallèle : une seule connexion 2FA à la fois.
- Prédire exactement le quota Apple. Le suivi local est une estimation, l'erreur Apple fait foi.
- Partager un compte entre plusieurs appareils.

## Decisions

### 1. Modèle `AppleAccount` stocké en liste ordonnée
`struct AppleAccount: Codable, Identifiable { id: String (adsid), email, teamID, teamName }`, stockée en JSON dans UserDefaults (`feather.appleAccounts`). L'ordre du tableau donne la priorité. La session de chaque compte va dans le Keychain sous `session.<adsid>`.
- *Pourquoi l'adsid comme identifiant* : il est stable pour un identifiant Apple et déjà renvoyé par `PlumeSessionInfo`, alors que l'email peut changer de casse.
- *Alternative écartée* : une instance de `AppleAccountManager` par compte. Cela dupliquerait l'état 2FA et le `_keepingSelection`, et compliquerait les vues qui observent un seul objet.

`AppleAccountManager` reste le seul objet observé. Il expose `accounts: [AppleAccount]`, garde un cache `[adsid: PlumeClient]` et paramètre toutes ses opérations (certificats, révocation, provisioning) par compte.

### 2. Rattachement app → compte, indexé par l'identifiant de base
Une nouvelle table `feather.appleAccount.attachments: [baseIdentifier: adsid]`. L'identifiant de base est celui de l'app avant l'ajout du suffixe d'équipe : c'est ce que `SigningView` connaît avant de choisir un compte. La table `certificates` existante (`bundleID suffixé → certUUID`) est conservée telle quelle : le bundle ID suffixé est déjà unique par équipe.
- *Alternative écartée* : indexer par bundle ID suffixé. On ne le connaît qu'après avoir choisi le compte, ce qui ne permet pas de verrouiller le sélecteur.

### 3. Sélection : fonction pure plus boucle de repli
- `candidates(for baseIdentifier, choice) -> [AppleAccount]`. Si l'app est attachée : uniquement son compte. Si l'utilisateur a choisi un compte : ce compte seul. En mode Auto : les comptes dans l'ordre, sans ceux qui ont une session expirée ou qui sont pleins d'après le suivi local.
- `certificate(for:...)` parcourt les candidats. Sur `AppleAccountError.appIDLimit` ou `.certificateLimit`, il passe au suivant, uniquement en mode Auto. Toute autre erreur arrête la boucle. Le premier succès enregistre le rattachement.
- Si la liste est épuisée, on lève `AppleAccountError.allAccountsExhausted([(account, reason, nextSlot?)])`.
- *Pourquoi* : la règle « quel compte essayer » se teste sans réseau, et le repli ne dépend que d'erreurs typées.

### 4. Erreur `app_id_limit:` typée dans PlumeKit
Côté Rust, dans `provision`, on détecte le refus d'Apple sur `qh_ensure_app_id` quand il s'agit de la limite d'App IDs, et on renvoie `app_id_limit:` (même mécanisme que `certificate_limit:`). Côté Swift, `PlumeError.isAppIDLimit` le traduit en `AppleAccountError.appIDLimit`.
- Le code ou le message exact d'Apple est à relever pendant le test (tâche 1.1). On compare sur le code QH plutôt que sur le texte quand il est disponible.

### 5. Suivi local du quota d'App IDs
Pour chaque compte, on garde la liste des dates de création d'App ID (`feather.appleAccount.appIDLog.<adsid>`). On ajoute une entrée quand on provisionne un bundle ID qui n'était pas encore rattaché à ce compte. Les entrées de plus de 7 jours sont ignorées. À 10 entrées, le compte est « plein » et la prochaine place se libère à la plus ancienne date + 7 jours.
- C'est une estimation : les App IDs créés par d'autres outils (Xcode, AltStore) n'y figurent pas. Le repli sur erreur Apple couvre ce cas, et l'erreur Apple remplit le journal pour éviter de réessayer avant la date estimée.
- *Si le test montre que la réponse `listAppIds` contient un quota* (`availableQuantity` ou équivalent), on lit ce champ au lieu du journal local. Cela ne change ni la spec ni le découpage.

### 6. Renouvellement de Feather
`SelfRenewal.blocker()` cherche le compte dont `teamID` correspond au profil de Feather (`accounts.first { $0.teamID == teamID }`) au lieu de comparer avec le compte courant. Feather est attaché à ce compte comme n'importe quelle app.

### 7. Limite d'apps par appareil
L'erreur d'installation d'iOS est reconnue par son message (installd : nombre maximal d'apps installées avec un profil de développement gratuit) dans le chemin d'installation IDevice, puis remplacée par un message explicite. Elle ne déclenche aucun repli de compte : l'installation a lieu après la signature, hors de la boucle de sélection.

### 8. UI
- Réglages, Apple ID : liste des comptes avec `onMove` (ordre), suppression par swipe, état (utilisable / reconnexion nécessaire / plein jusqu'au …), et un bouton « Ajouter un compte » qui réutilise le formulaire de connexion et la feuille 2FA. Le sélecteur d'équipe et la liste des certificats passent dans un écran de détail par compte.
- Signature : le toggle « Sign with Apple ID » est conservé. Le libellé email est remplacé par un `Picker` (Auto, puis les comptes), désactivé et forcé sur le compte attaché quand l'app est déjà rattachée.

## Risks / Trade-offs

- [Le suivi local sous-estime le quota (App IDs créés hors de Feather)] → Le repli sur erreur Apple reste la vraie source, et l'erreur met à jour le journal.
- [Le message d'Apple pour la limite d'App IDs change ou varie selon la langue] → On compare d'abord sur le code QH. À défaut, une erreur non reconnue échoue franchement, sans repli silencieux.
- [Plusieurs comptes sur le même appareil réduisent les places de certificats (2 par compte)] → Aucun impact croisé : chaque compte a ses propres certificats. `allowCertificateReset` reste un réglage global qui ne s'applique qu'aux certificats de Feather.
- [Supprimer un compte rend ses apps impossibles à renouveler] → Une confirmation à la suppression indique combien d'apps sont attachées à ce compte.
- [Deux connexions 2FA lancées en même temps] → `_askTwoFactor` annule déjà la précédente, et l'UI bloque l'ajout d'un compte pendant une connexion.

## Migration Plan

1. Au lancement, si `feather.appleAccounts` est absent et que `feather.appleAccount.email` et `teamID` existent : on construit un `AppleAccount` à partir du `adsid` de la session `session` du Keychain, on recopie la session sous `session.<adsid>`, puis on supprime les anciennes clés.
2. Rattachements : chaque entrée de `certificates` dont le bundle ID se termine par `.<teamID>` donne `baseIdentifier → adsid`.
3. Sans session restaurable (Keychain vide), on crée tout de même le compte, à l'état « reconnexion nécessaire ».
4. Retour en arrière : les anciennes clés ne sont supprimées qu'après une écriture réussie des nouvelles. En cas de downgrade, l'ancienne version voit « non connecté » et il suffit de se reconnecter.

## Open Questions

- La réponse QH `listAppIds` expose-t-elle un quota restant ? Si oui, on l'utilise à la place du journal local (décision 5). Réponse via la tâche 1.2.
