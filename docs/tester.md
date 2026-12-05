# Tester Fullmanny pas à pas

Chaque étape indique la commande, le résultat attendu et s'il faut une capture d'écran. En cas d'erreur, garde la capture : un bug résolu se raconte très bien.

| # | Commande | Résultat attendu | Capture |
|---|---|---|---|
| 1 | `make env` | `.env created` | non (contient des secrets) |
| 2 | `make tls` | `Certificates created` | non |
| 3 | `make hosts` | `/etc/hosts updated` | non |
| 4 | `make up` | Tous les conteneurs démarrent ; `fullmanny` redémarre en boucle tant que Vault n'est pas configuré (normal) | non |
| 5 | `make vault-init` | `Vault is unsealed` | non (contient des clés) |
| 6 | `make vault-configure` | 6 étapes puis `Vault configured, site restarted` | oui : `01-vault-configure.png` |
| 7 | `make sso` (attendre ~2 min après l'étape 4) | `1/3`, `2/3`, `3/3` puis `SSO ready` | oui : `02-sso.png` |
| 8 | `make ps` | Tout en `Up`, `vault` et `fullmanny` compris | oui : `03-ps.png` |
| 9 | Firefox : `https://fullmanny.lab` | Page d'accueil, « Vault actif », « SSO actif » | oui : `04-accueil.png` |
| 10 | Firefox : `https://fullmanny.lab/securite` | Compte `v-approle-fullmanny…`, durée restante | oui : `05-securite.png` |
| 11 | Envoyer un message sur `/contact` | « Merci, votre message a bien été envoyé » | oui : `06-contact.png` |
| 12 | Firefox : `https://fullmanny.lab/admin` | Redirection vers Authentik ; connexion `akadmin` ; liste des messages | oui : `07-admin-sso.png` et `08-admin.png` |
| 13 | `make db-roles` | Un compte `v-approle-fullmanny-…` avec sa date d'expiration | oui : `09-db-roles.png` |
| 14 | `make revoke-db` puis recharger `/securite` | Nouveau compte temporaire, le site fonctionne | oui : `10-revoke.png` |
| 15 | `make ban-test` | `Before ban: 200`, `During ban: 403`, `[OK]` | oui : `11-crowdsec.png` |
| 16 | `make e2e` | `All checks passed.` | oui : `12-e2e.png` |
| 17 | `make attack` | 4 attaques en 403, `All attacks stopped.` | oui : `13-attack.png` |
| 18 | `make zap` | Rapport dans `reports/zap/zap-report.html` | oui : `14-zap.png` |
| 19 | `make backup` puis `make restore-test` | `[OK] The latest backup restores` | oui : `15-restore.png` |
| 20 | `make vault-lockdown` (choisir un mot de passe, recopier les 5 clés sur papier, taper `SAVED`) | `Locked down.` | **non** (clés à l'écran) |
| 21 | `docker restart vault && make vault-unseal` (taper 3 des 5 clés) | `Vault unsealed.` | oui, après effacement de l'écran : `16-unseal.png` |
| 22 | `make db-roles` puis `make revoke-db` (mot de passe admin Vault demandé) | Le site continue de fonctionner | oui : `17-revoke-admin.png` |

Le mot de passe `akadmin` est la valeur `AUTHENTIK_BOOTSTRAP_PASSWORD` du fichier `.env` (`grep AUTHENTIK_BOOTSTRAP_PASSWORD .env`).

## Après un redémarrage du PC

```bash
make up
make vault-unseal     # Vault redémarre toujours scellé : c'est voulu (après lockdown, tape 3 clés)
```

## Libérer la mémoire

```bash
make down             # garde les données
make clean            # supprime tout, secrets compris
```

L'étape 20 est irréversible : sans 3 des 5 clés, Vault ne peut plus être descellé. Pour refaire les tests depuis zéro : `make clean` puis `make setup`.
