# Spec Delta

## Purpose

Permettre de signer des apps avec plusieurs comptes Apple, en gardant chaque app sur le compte qui l'a signée et en choisissant automatiquement un compte qui a encore du quota pour les nouvelles apps.

## ADDED Requirements

### Requirement: Plusieurs comptes Apple enregistrés
Le système SHALL permettre d'enregistrer plusieurs comptes Apple, chacun avec sa propre session et son équipe, sans jamais conserver le mot de passe. Un même identifiant Apple MUST NOT être enregistré deux fois.

#### Scenario: Ajout d'un second compte
- **WHEN** l'utilisateur, déjà connecté avec un compte, se connecte avec un autre identifiant Apple (2FA compris)
- **THEN** les deux comptes apparaissent dans la liste des comptes et restent connectés tous les deux

#### Scenario: Compte déjà présent
- **WHEN** l'utilisateur se connecte avec un identifiant Apple déjà enregistré
- **THEN** la session de ce compte est remplacée et aucun doublon n'apparaît dans la liste

#### Scenario: Suppression d'un compte
- **WHEN** l'utilisateur supprime un compte de la liste
- **THEN** sa session est effacée et les autres comptes restent connectés

### Requirement: Ordre de priorité des comptes
Le système SHALL laisser l'utilisateur choisir l'ordre de priorité des comptes. Le mode Auto MUST essayer les comptes dans cet ordre.

#### Scenario: Réordonnancement
- **WHEN** l'utilisateur place le compte B avant le compte A
- **THEN** la prochaine nouvelle app signée en mode Auto essaie d'abord le compte B

### Requirement: État de chaque compte
Le système SHALL afficher pour chaque compte son équipe et son état : utilisable, session expirée, ou plein, avec dans ce dernier cas la date estimée de la prochaine place libre.

#### Scenario: Session expirée
- **WHEN** la session d'un compte ne peut plus être restaurée
- **THEN** le compte est affiché comme « reconnexion nécessaire » et propose de se reconnecter

### Requirement: App attachée à son compte de signature
Une app signée avec un identifiant Apple SHALL rester attachée au compte qui l'a signée la première fois. Toute re-signature ou tout renouvellement de cette app MUST utiliser ce compte et garder le même bundle ID.

#### Scenario: Re-signature d'une app attachée
- **WHEN** l'utilisateur re-signe une app déjà signée avec le compte A
- **THEN** la signature utilise le compte A et le bundle ID est inchangé, même si le compte B est premier dans l'ordre de priorité

#### Scenario: Compte attaché absent
- **WHEN** l'utilisateur re-signe une app dont le compte attaché a été supprimé ou a une session expirée
- **THEN** la signature échoue avec un message qui nomme ce compte et demande de s'y reconnecter, sans basculer sur un autre compte

### Requirement: Renouvellement de Feather sur son propre compte
Le renouvellement de Feather lui-même SHALL utiliser le compte dont l'équipe correspond à celle du profil de Feather, quel que soit l'ordre de priorité.

#### Scenario: Feather signé par le deuxième compte
- **WHEN** Feather a été signé par l'équipe du compte B et que le compte A est premier dans l'ordre
- **THEN** le renouvellement utilise le compte B

#### Scenario: Aucun compte de la bonne équipe
- **WHEN** aucun compte enregistré n'a l'équipe du profil de Feather
- **THEN** le renouvellement est bloqué avec un message qui nomme l'équipe attendue

### Requirement: Choix du compte à la signature
L'écran de signature SHALL proposer un choix de compte : Auto (par défaut) ou un compte précis. Pour une app déjà attachée, le choix MUST être verrouillé sur le compte attaché.

#### Scenario: Nouvelle app, choix par défaut
- **WHEN** l'utilisateur ouvre l'écran de signature d'une app jamais signée avec un identifiant Apple
- **THEN** le choix affiché est Auto

#### Scenario: Choix manuel
- **WHEN** l'utilisateur choisit le compte B pour une nouvelle app
- **THEN** l'app est signée avec le compte B, sans repli vers un autre compte en cas d'échec

#### Scenario: App déjà attachée
- **WHEN** l'utilisateur ouvre l'écran de signature d'une app attachée au compte A
- **THEN** le choix affiche le compte A et ne peut pas être modifié

### Requirement: Sélection automatique avec repli
En mode Auto, le système SHALL essayer les comptes utilisables dans l'ordre de priorité et passer au suivant quand Apple refuse pour une limite d'App IDs ou de certificats. Un compte dont la session a expiré MUST être sauté.

#### Scenario: Premier compte plein
- **WHEN** une nouvelle app est signée en mode Auto et qu'Apple refuse le compte A pour une limite d'App IDs
- **THEN** le système essaie le compte B, et si B réussit, l'app est attachée au compte B

#### Scenario: Compte connu comme plein
- **WHEN** le compte A a créé 10 App IDs au cours des 7 derniers jours d'après le suivi local
- **THEN** le mode Auto passe directement au compte suivant sans appeler Apple pour le compte A

#### Scenario: Autre erreur
- **WHEN** Apple refuse le compte A pour une raison qui n'est pas une limite (réseau, appareil non appairé, etc.)
- **THEN** la signature échoue avec cette erreur, sans essayer les autres comptes

### Requirement: Tous les comptes épuisés
Quand aucun compte ne peut signer une nouvelle app, le système SHALL afficher une erreur qui donne pour chaque compte la raison et, s'il est plein, la date estimée de la prochaine place libre.

#### Scenario: Aucun compte disponible
- **WHEN** tous les comptes sont pleins ou ont une session expirée
- **THEN** l'erreur liste chaque compte avec sa raison et la date de la prochaine place libre estimée

### Requirement: Limite d'apps par appareil
Quand iOS refuse l'installation parce que l'appareil a atteint son nombre maximal d'apps sideloadées actives, le système SHALL l'expliquer clairement et MUST NOT présenter un autre compte comme solution.

#### Scenario: Quatrième app refusée par iOS
- **WHEN** l'installation échoue parce que la limite d'apps actives de l'appareil est atteinte
- **THEN** le message indique que cette limite vient de l'appareil et qu'il faut supprimer une app sideloadée

### Requirement: Migration depuis le compte unique
Au premier lancement après la mise à jour, le compte déjà connecté SHALL devenir le premier compte de la liste et les apps qu'il a déjà signées MUST lui être attachées, sans demander de reconnexion.

#### Scenario: Mise à jour avec un compte connecté
- **WHEN** Feather se lance pour la première fois après la mise à jour avec un compte connecté et des apps signées
- **THEN** ce compte est le premier de la liste, toujours connecté, et ses apps lui sont attachées
