# Spec Delta

## Purpose

Garantit que le port du service de remote pairing (`_remotepairing._tcp`) utilisé pour ouvrir le tunnel RSD provient d'une annonce Bonjour vérifiée, et non d'un hôte quelconque du réseau local, et que le tunnel ouvert est bien celui de l'appareil appairé.

## ADDED Requirements

### Requirement: Annonce Bonjour vérifiée
Lors de la découverte du port RSD, Feather SHALL n'accepter une annonce `_remotepairing._tcp` que si sa cible SRV résout vers l'adresse du peer VPN de l'appareil (`HeartbeatManager.shared.ipAddress`) ; les annonces des autres hôtes SHALL être ignorées.

#### Scenario: Annonce légitime du téléphone
- **WHEN** le téléphone appairé annonce `_remotepairing._tcp` avec une cible résolvant vers l'adresse VPN du peer
- **THEN** le port annoncé est retenu pour le tunnel

#### Scenario: Annonce usurpée sur le LAN
- **WHEN** un autre hôte du réseau local annonce `_remotepairing._tcp` avec une cible ne résolvant pas vers l'adresse VPN du peer
- **THEN** l'annonce est ignorée et le port annoncé n'est pas retenu

### Requirement: Pas de repli sur une interface quelconque
Feather SHALL NOT retenir le port d'une annonce située sur une interface autre que celle du peer VPN ; s'il n'y a aucune annonce vérifiée, Feather SHALL conserver le port de repli par défaut (49152) et l'indiquer dans le diagnostic.

#### Scenario: Aucune annonce vérifiée
- **WHEN** aucune annonce `_remotepairing._tcp` vérifiée n'est trouvée dans le délai de découverte
- **THEN** le port utilisé reste 49152 et le diagnostic indique qu'aucune annonce vérifiée n'a été trouvée

### Requirement: Tunnel contrôlé contre le pairing file
Avant d'utiliser un tunnel RSD pour le provisioning (lecture de l'UDID, install), Feather SHALL comparer l'UDID lu dans le handshake RSD (`rsd_get_uuid`) à l'UDID du pairing file importé et SHALL refuser le tunnel en cas de différence.

#### Scenario: UDID identique
- **WHEN** le tunnel RSD répond avec un UDID égal à celui du pairing file
- **THEN** le tunnel est accepté pour le provisioning

#### Scenario: UDID différent
- **WHEN** le tunnel RSD répond avec un UDID différent de celui du pairing file
- **THEN** le tunnel est fermé et une erreur explicite est affichée, sans contacter Apple

### Requirement: Diagnostic conservé
La découverte du port SHALL continuer de produire un diagnostic textuel (nombre d'annonces, ports trouvés, raison d'un éventuel repli) affiché quand une installation échoue.

#### Scenario: Échec d'installation avec diagnostic
- **WHEN** une installation via le tunnel échoue
- **THEN** le message d'erreur inclut le diagnostic de la découverte du port RSD
