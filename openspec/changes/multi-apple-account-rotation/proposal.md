# Proposal

## Why

Un compte Apple gratuit est limité à 10 App IDs par période de 7 jours et à 2 certificats de développement. Or Feather ne gère qu'un seul identifiant Apple (`AppleAccountManager` est un singleton à une seule session). Dès qu'un compte atteint une de ces limites, il devient impossible de signer une nouvelle app jusqu'à la semaine suivante, même si l'utilisateur possède d'autres comptes Apple.

## What Changes

- Feather enregistre **plusieurs comptes Apple**, chacun avec sa session (Keychain), son équipe et son état (connecté, session expirée). L'utilisateur choisit leur ordre de priorité dans Réglages.
- Chaque app signée avec un identifiant Apple est **attachée au compte qui l'a signée la première fois**. Les re-signatures et les renouvellements (SelfRenewal compris) utilisent toujours ce compte, car changer de compte changerait le bundle ID (suffixé par le teamID) : on aurait une app en double et les données de l'app seraient perdues.
- Les **nouvelles apps** sont signées en mode **Auto** : Feather prend les comptes dans l'ordre de priorité et passe au suivant quand Apple renvoie une erreur de limite (App ID ou certificat). Un compte dont on sait qu'il est plein (compteur local des App IDs créés depuis moins de 7 jours) est sauté directement, et un compte dont la session a expiré est sauté et signalé.
- L'écran de signature remplace le libellé « Certificate : email » par un **sélecteur de compte** (Auto par défaut, ou un compte précis). Pour une app déjà attachée, ce sélecteur est verrouillé sur son compte.
- Quand tous les comptes sont pleins, Feather affiche une erreur qui indique, pour chaque compte, la raison et la date estimée de la prochaine place libre.
- **Migration** : le compte unique actuel devient le compte n°1, et les apps qu'il a déjà signées lui sont attachées.
- Hors périmètre : la limite de **3 apps actives par appareil**, contrôlée par iOS et non par compte. La rotation ne la contourne pas : Feather affiche seulement un message clair quand l'installation échoue pour cette raison. Les comptes payants ne sont pas concernés (aucune rotation nécessaire), mais ils restent utilisables comme compte de la liste.

## Capabilities

### New Capabilities
- `apple-account-rotation` : gestion de plusieurs comptes Apple, rattachement d'une app à son compte de signature, et choix automatique d'un compte disposant encore de quota pour une nouvelle app.

### Modified Capabilities
<!-- Aucune : openspec/specs/ est vide. -->

## Impact

- Code :
  - `Feather/Backend/AppleAccount/AppleAccountManager.swift` : passage d'un compte unique à une liste de comptes (session, équipe, clients `PlumeClient` par compte), table app → compte, sélection Auto avec repli.
  - `Feather/Backend/AppleAccount/KeychainStore.swift` : une session par compte (clé de Keychain incluant l'identifiant du compte).
  - `Feather/Backend/AppleAccount/SelfRenewal.swift` : vérifie le compte attaché à Feather au lieu du compte « courant ».
  - `Feather/Views/Settings/Apple Account/AppleAccountView.swift` : liste des comptes, ajout, suppression, réordonnancement, état de chaque compte.
  - `Feather/Views/Signing/SigningView.swift` : sélecteur de compte (Auto / compte précis, verrouillé si l'app est attachée).
  - `Feather/Views/Settings/Reset/ResetView.swift` : la réinitialisation déconnecte tous les comptes.
  - `Feather/Resources/Localizable.xcstrings` : nouvelles chaînes.
- PlumeKit : il faudra peut-être exposer `qh_list_app_ids` pour lire le quota réel côté Apple (dépend d'un test préalable). La clé de signature est déjà rangée par équipe (`config_dir/keys/<team_id>`) : un seul `config_dir` et un seul état anisette restent partagés.
- Données : nouvelles clés UserDefaults/Keychain, avec une migration au premier lancement depuis les clés à compte unique.
- Dépendances : aucune nouvelle.
