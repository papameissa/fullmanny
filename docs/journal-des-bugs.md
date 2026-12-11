# Journal des bugs trouvés pendant les tests

Fullmanny a été testé de bout en bout sur une machine Kali de 4 Go de RAM. Chaque bug ci-dessous a été révélé par un test, analysé, corrigé, puis vérifié.

| # | Symptôme | Cause | Correction |
|---|---|---|---|
| 1 | Ligne `fullmanny.fullmanny.lab` en trop dans `/etc/hosts` | Le dossier du site était traité comme une application à sous-domaine | `hosts.sh` ignore le dossier du site, servi sur le domaine principal |
| 2 | Traefik ne démarre pas : « Address already in use » | Le site, démarré avant Traefik, avait reçu l'adresse fixe réservée à Traefik | Plage d'adresses dynamiques `.128/25` sur le réseau `edge` |
| 3 | `make ban-test` : 200 au lieu de 403 | Avec la plage `.128/25`, Docker avait déplacé la passerelle : le trafic local venait de `.128` | Passerelle fixée à `172.31.0.1` |
| 4 | Erreur gunicorn « Read-only file system » | Gunicorn écrit sa socket de contrôle dans `$HOME`, conteneur en lecture seule | `HOME=/tmp` (tmpfs) dans l'image |
| 5 | `make sso` : délai dépassé | Premier démarrage d'Authentik lent avec peu de RAM | Délai de l'API porté à 90 s |
| 6 | `make revoke-db` sans effet immédiat | Révocation asynchrone (« queued ») | Option `-sync` |
| 7 | Révocation refusée : `permission denied for column "tableoid"` | `REVOKE ALL` exécuté par un compte non propriétaire | Révocation exacte des droits accordés (`SELECT, INSERT`, `USAGE`) |
| 8 | WAF : injections SQL et XSS non bloquées | Seules les règles de virtual patching étaient actives | Règles OWASP CRS en mode bloquant (`crs-inband`) |
| 9 | Page d'accueil à 28 s, ZAP abandonne | Vérifications en direct séquentielles, bloquantes pour le visiteur | Vérifications parallèles, servies depuis le cache et rafraîchies en arrière-plan |
| 10 | Avertissements ZAP (cache, isolation) | En-têtes absents | `Cache-Control: no-store, no-cache, must-revalidate`, COEP et CORP |
| 11 | `make restore-test` bloqué | Restic doit écrire un verrou, dépôt monté en lecture seule | Montage en lecture-écriture |
| 12 | Connexion admin Vault : « permission denied » | Verrouillage anti-force brute de Vault après 5 échecs | `make vault-breakglass` lève le verrouillage en plus de réinitialiser le mot de passe |

Captures de l'état avant correction : [bugs 3](captures/bugs/ban-test-mauvaise-passerelle.png), [8](captures/bugs/waf-avant-owasp-crs.png), [10](captures/bugs/zap-avant-corrections.png) et [premier passage de make e2e](captures/bugs/e2e-premier-passage.png).

Les tests eux-mêmes ont aussi été corrigés : nom de compte Vault tronqué (`v-approle-fullmann`), attente de la synchronisation du bouncer CrowdSec, attente du site avant le scan ZAP.

## Deux tests qui mentaient

Un test qui ne peut pas échouer ne prouve rien. Ces deux-là ont été trouvés en relisant les résultats, pas seulement la dernière ligne.

| # | Symptôme | Cause | Correction |
|---|---|---|---|
| 13 | « Site still works after revoking every DB account » en `[OK]` alors que la connexion admin à Vault venait d'échouer | Le test ignorait le code retour de `revoke-db` : le site marchait simplement avec son ancien compte | Trois vérifications : la révocation a réussi, les anciens comptes ont disparu de PostgreSQL (par leur nom complet), le site reprend avec un compte neuf |
| 14 | « Request flood is rate limited » vert puis rouge d'un passage à l'autre | Un `curl` et une poignée de main TLS par requête : sur 4 Go de RAM, 250 requêtes duraient plus de 5 s et le budget avait le temps de se recharger | Un seul `curl` envoie 400 requêtes sur des connexions réutilisées, en moins d'une seconde |

