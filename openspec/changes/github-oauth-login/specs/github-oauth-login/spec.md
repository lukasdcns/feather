# Spec Delta

## Purpose

Permettre à l'utilisateur de connecter Feather à GitHub sans manipuler de token, et à Feather de garder cet accès valide tant que GitHub l'autorise.

## ADDED Requirements

### Requirement: Connexion par code
Feather SHALL proposer « Se connecter à GitHub » dans Réglages > GitHub. Feather SHALL afficher le code fourni par GitHub, permettre de le copier et d'ouvrir la page de saisie de GitHub, puis attendre l'autorisation sans interroger GitHub plus souvent que l'intervalle qu'il impose.

#### Scenario: Autorisation acceptée
- **WHEN** l'utilisateur touche « Se connecter à GitHub », entre le code affiché sur github.com et accepte
- **THEN** Feather affiche « Connecté » avec le login du compte GitHub, sans afficher aucun jeton

#### Scenario: Autorisation refusée ou annulée
- **WHEN** l'utilisateur refuse sur github.com, ou annule dans Feather
- **THEN** Feather arrête d'attendre et reste déconnecté, avec un message pour un refus

#### Scenario: Code expiré
- **WHEN** le code expire avant l'autorisation
- **THEN** Feather arrête d'attendre et propose de recommencer

### Requirement: Accès conservé et renouvelé
Feather SHALL garder l'accès dans le Keychain de l'appareil, non synchronisé, et SHALL le renouveler avant son échéance sans action de l'utilisateur. Un seul renouvellement MUST être en cours à la fois.

#### Scenario: Après relance
- **WHEN** l'utilisateur relance Feather moins de 8 heures après la connexion
- **THEN** Feather est toujours connecté et lit les sources privées

#### Scenario: Accès échu
- **WHEN** Feather revient au premier plan plus de 8 heures après le dernier renouvellement, avant l'échéance du jeton de renouvellement
- **THEN** Feather renouvelle l'accès et lit les sources privées sans demander de se reconnecter

#### Scenario: Renouvellement impossible
- **WHEN** GitHub refuse le renouvellement (jeton de renouvellement expiré ou autorisation révoquée)
- **THEN** Feather efface la session et l'écran GitHub demande de se reconnecter

### Requirement: Déconnexion
Feather SHALL permettre de se déconnecter : les jetons de la session MUST être effacés de l'appareil, et l'écran SHALL indiquer où révoquer l'autorisation sur github.com.

#### Scenario: Se déconnecter
- **WHEN** l'utilisateur touche « Se déconnecter »
- **THEN** Feather n'envoie plus le jeton de la session et l'écran propose de se connecter

### Requirement: Seule la connexion GitHub donne accès
Feather SHALL envoyer uniquement le jeton d'accès de la session GitHub, selon la règle d'hôtes de `private-github-sources`. Feather MUST NOT proposer de coller un token, et SHALL effacer au lancement un token collé enregistré par une version précédente.

#### Scenario: Ancien token collé
- **WHEN** Feather est mis à jour sur un appareil où un token collé était enregistré
- **THEN** ce token est effacé et l'écran GitHub propose de se connecter

#### Scenario: Pas de session
- **WHEN** l'utilisateur n'est pas connecté à GitHub
- **THEN** aucune requête ne porte de jeton GitHub
