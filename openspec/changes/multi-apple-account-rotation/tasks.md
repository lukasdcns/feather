# Tasks

## 1. Tests préalables côté Apple

- [ ] 1.1 Faire atteindre la limite d'App IDs à un compte de test, relever le code et le message QH renvoyés par `qh_ensure_app_id`, et noter le résultat dans design.md (décision 4)
- [ ] 1.2 Afficher le JSON brut de `qh_list_app_ids` pour un compte gratuit, vérifier s'il contient un quota restant, et mettre à jour la décision 5 et l'Open Question de design.md avec la réponse
- [ ] 1.3 Relever le message exact d'iOS quand l'appareil refuse une 4ᵉ app sideloadée (installation via IDevice), et le noter dans design.md (décision 7)

## 2. PlumeKit : erreur de limite d'App IDs typée

- [ ] 2.1 Dans `PlumeKit/rust/src/lib.rs`, renvoyer `app_id_limit:` quand `qh_ensure_app_id` échoue pour cause de quota (code relevé en 1.1), et ajouter un test unitaire de la détection ; vérifier avec `cargo test` dans `PlumeKit/rust`
- [ ] 2.2 Si 1.2 a trouvé un champ de quota : l'exposer via une fonction FFI `plume_app_id_quota` et `PlumeClient.appIDQuota(teamId:)` ; vérifier avec `cargo test` et un appel réel qui affiche le quota d'un compte de test
- [ ] 2.3 Ajouter `PlumeError.isAppIDLimit` côté Swift, reconstruire le xcframework avec `PlumeKit/scripts`, et vérifier que Feather compile (`xcodebuild` sur le schéma Feather)

## 3. Modèle multi-compte et migration

- [ ] 3.1 Ajouter le modèle `AppleAccount` et la liste ordonnée `feather.appleAccounts`, avec une session Keychain par compte (`session.<adsid>`) ; vérifier que Feather compile
- [ ] 3.2 Faire tourner `AppleAccountManager` sur plusieurs comptes : cache `[adsid: PlumeClient]`, `signIn` qui ajoute ou remplace un compte sans doublon, `remove(account)`, `move(fromOffsets:toOffset:)`, et listage/révocation de certificats par compte ; vérifier sur appareil en ajoutant deux comptes, puis en relançant l'app pour confirmer que les deux sessions sont restaurées
- [ ] 3.3 Implémenter la migration au lancement (design, Migration Plan, étapes 1 à 3) ; vérifier sur appareil en installant la version actuelle connectée avec une app signée, puis la nouvelle version : le compte est n°1, toujours connecté, et l'app lui est attachée
- [ ] 3.4 Mettre à jour `ResetView` pour déconnecter tous les comptes et vider le rattachement et le journal ; vérifier sur appareil qu'après une réinitialisation, la liste des comptes est vide

## 4. Rattachement et sélection Auto

- [ ] 4.1 Ajouter la table de rattachement `baseIdentifier → adsid` et l'enregistrer au premier provisioning réussi ; vérifier sur appareil qu'une re-signature réutilise le même compte et le même bundle ID
- [ ] 4.2 Ajouter le journal local d'App IDs par compte (fenêtre de 7 jours, plein à 10, date de prochaine place), alimenté par les créations et par les erreurs `appIDLimit` ; vérifier en simulant 10 entrées que l'état du compte passe à « plein jusqu'au … »
- [ ] 4.3 Implémenter `candidates(for:choice:)` et la boucle de repli dans `certificate(for:...)`, avec les erreurs `appIDLimit` et `allAccountsExhausted` ; vérifier sur appareil avec deux comptes, le premier marqué plein : la nouvelle app est signée et attachée au second
- [ ] 4.4 Refuser le repli pour une app attachée ou un choix manuel, avec un message qui nomme le compte ; vérifier sur appareil en déconnectant le compte attaché puis en re-signant l'app : échec avec le bon message, aucun autre compte n'est utilisé
- [ ] 4.5 Adapter `SelfRenewal.blocker()` et `renew()` pour utiliser le compte dont l'équipe correspond au profil de Feather ; vérifier sur appareil, avec Feather signé par le compte n°2, que le renouvellement passe par ce compte

## 5. Interface

- [ ] 5.1 Dans Réglages, Apple ID : liste des comptes (réordonnancement, suppression avec confirmation qui indique le nombre d'apps attachées, état de chaque compte), « Ajouter un compte », et un écran de détail par compte (équipe, certificats) ; vérifier sur appareil chaque action
- [ ] 5.2 Dans `SigningView`, remplacer le libellé email par un `Picker` (Auto puis les comptes), verrouillé sur le compte attaché quand l'app est rattachée, et adapter l'identifiant affiché au compte choisi ; vérifier sur appareil pour une nouvelle app et pour une app déjà attachée
- [ ] 5.3 Afficher le message `allAccountsExhausted` (raison et date par compte) et le message spécifique à la limite d'apps de l'appareil (relevé en 1.3) dans le chemin d'installation ; vérifier sur appareil avec tous les comptes pleins, puis avec une 4ᵉ app
- [ ] 5.4 Ajouter les chaînes FR de toutes les nouvelles UI et erreurs dans `Localizable.xcstrings` ; vérifier qu'aucune chaîne ne s'affiche non traduite avec l'appareil en français

## 6. Vérification d'ensemble

- [ ] 6.1 Parcours complet sur appareil avec 2 comptes gratuits : signer de nouvelles apps jusqu'au basculement automatique, re-signer une app de chaque compte, renouveler Feather, et confirmer que chaque scénario de `specs/apple-account-rotation/spec.md` est observé
