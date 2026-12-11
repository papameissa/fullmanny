# Fullmanny : un portfolio qui tourne sur la plateforme de sécurité qu'il présente

![CI](https://github.com/papameissa/fullmanny/actions/workflows/ci.yml/badge.svg)

Fullmanny est mon site portfolio, et aussi la démonstration vivante de mes projets. Le site est une application comme une autre, branchée sur un socle de sécurité open source :

- **PME Secure Stack** : HTTPS automatique (Traefik), prévention d'intrusion (CrowdSec), SSO avec double authentification (Authentik), supervision (Uptime Kuma), sauvegardes chiffrées (Restic) ;
- **SecureOps / HashiCorp Vault** : aucun mot de passe dans le code ; le site obtient un compte PostgreSQL **temporaire** pour enregistrer les messages de contact ;
- **DevSecOps** : chaque push passe par les tests, Bandit, pip-audit, Gitleaks, Trivy, OWASP ZAP et un test de bout en bout de toute la plateforme.

La page **Sécurité en direct** du site affiche, à l'instant, les adresses bloquées par CrowdSec, l'état de Vault et le compte de base de données temporaire utilisé.

## Niveau de sécurité

| Couche | Mesure | Vérifiée par |
|---|---|---|
| Réseau | HTTPS imposé, TLS 1.2 minimum avec chiffrements AEAD à confidentialité persistante uniquement, en-têtes stricts | `make e2e` |
| Déni de service | Budget de requêtes par IP (plus strict sur la page de connexion SSO), journaux Docker plafonnés pour qu'un flot ne remplisse pas le disque | `make e2e` |
| Pare-feu applicatif | CrowdSec AppSec : injections SQL, XSS, CVE connues ; bloque si le WAF tombe | `make attack` |
| Réputation | CrowdSec bannit les adresses qui récidivent | `make ban-test` |
| Identité | `/admin` derrière SSO + double authentification | `make e2e` |
| Secrets | Vault, comptes PostgreSQL d'une heure, clés de descellement hors serveur | `make e2e`, `make vault-lockdown` |
| Formulaire de contact | Jeton CSRF, champ piège, délai minimal de saisie, 3 messages par IP toutes les 10 min ; robots ignorés en silence | `make test`, `make e2e` |
| Conteneurs | Aucun conteneur ne peut gagner de privilèges (`no-new-privileges`) ; site en lecture seule et non-root ; Traefik sans accès direct au socket Docker ; versions des logiciels non affichées | `make e2e`, `make test` |
| Sauvegardes | Chiffrées, et restaurées chaque semaine dans une base jetable | `make restore-test` |
| Code | Gitleaks, Bandit, pip-audit, Trivy, ZAP à chaque push | CI |

Limites connues : pas de SIEM (ELK/Wazuh ne tiennent pas dans 4 Go de RAM, voir le projet CyberDefense Lab) et un seul serveur.

## Résultats des tests

Testé sur Kali Linux, 4 Go de RAM :

| Test | Résultat |
|---|---|
| `make e2e` | 32/32 vérifications réussies |
| `make attack` | Injections SQL, XSS, `.env`, `.git` bloqués ; trafic normal en 200 |
| `make zap` (OWASP ZAP) | 0 échec, 66 contrôles réussis, 2 avertissements informatifs |
| `make ban-test` | 200 avant, 403 pendant le bannissement |
| `make revoke-db` | Comptes de base révoqués, le site se rétablit seul |
| `make restore-test` | Sauvegarde restaurée dans une base jetable |
| `make vault-lockdown` puis `make vault-breakglass` | Clés hors serveur, récupération d'urgence avec 3 clés |

Les 12 bugs trouvés pendant ces tests, les 2 tests trompeurs démasqués, et leurs corrections, sont dans [docs/journal-des-bugs.md](docs/journal-des-bugs.md).

## Captures

Toutes les captures viennent des tests réels ; les clés et adresses personnelles sont masquées.

| Le site | La sécurité en direct |
|---|---|
| ![Accueil](docs/captures/04-accueil.png) | ![Sécurité en direct](docs/captures/05-securite.png) |
| **Espace admin derrière le SSO** | **Double authentification exigée** |
| ![Connexion SSO](docs/captures/07-admin-sso.png) | ![Code MFA](docs/captures/20-mfa-code.png) |
| **Tests de bout en bout : 26/26** | **Attaques bloquées par le WAF** |
| ![e2e](docs/captures/12-e2e.png) | ![Attaques](docs/captures/13-attack.png) |
| **OWASP ZAP : 0 échec** | **Bannissement CrowdSec** |
| ![ZAP](docs/captures/14-zap.png) | ![CrowdSec](docs/captures/11-crowdsec.png) |
| **Vault : comptes de base temporaires** | **Révocation, le site se rétablit seul** |
| ![Comptes temporaires](docs/captures/09-db-roles.png) | ![Révocation](docs/captures/10-revoke.png) |
| **Sauvegarde restaurée** | **Clés de Vault hors serveur** |
| ![Restauration](docs/captures/15-restore.png) | ![Lockdown](docs/captures/16-lockdown.png) |

Les autres captures (installation, descellement, MFA) sont dans [docs/captures](docs/captures), et l'état avant chaque correction de bug dans [docs/captures/bugs](docs/captures/bugs).

## Architecture

```mermaid
graph LR
  visitor["Visiteurs"] -->|443| traefik["Traefik<br/>HTTPS"]
  traefik --> cs{"CrowdSec<br/>bouncer"}
  cs -->|"/ , /projets, /contact"| site["Site Fullmanny<br/>(Flask, lecture seule)"]
  cs -->|"/admin"| ak["Authentik<br/>SSO + MFA"] --> site
  site -->|"AppRole (TLS)"| vault["HashiCorp Vault"]
  vault -->|"compte temporaire 1 h"| db[("PostgreSQL<br/>messages")]
  site -->|"avec ce compte"| db
  site -.lit l'état.-> crowdsec["CrowdSec LAPI"]
  traefik -.journaux.-> crowdsec
```

| Réseau Docker | Membres | Rôle |
|---|---|---|
| `edge` | Traefik, site, Authentik, CrowdSec, Uptime Kuma | Exposé via Traefik uniquement |
| `secrets` (172.32.0.0/24) | Vault, site, base du site | L'AppRole du site ne fonctionne que depuis 172.32.0.20 |
| `backend` | Authentik et sa base | Isolé |

## Pages du site

| Adresse | Accès | Contenu |
|---|---|---|
| `/` | public | Présentation, état de la plateforme en direct |
| `/projets` et `/projets/<nom>` | public | Projets, résultats, liens GitHub |
| `/securite` | public | Attaques bloquées, état de Vault et d'Authentik |
| `/contact` | public | Formulaire (CSRF, limitation de débit, piège à robots) |
| `/admin` | **SSO + MFA** | Messages reçus |

Le contenu des projets est dans `site/content/projects.yml` : il se met à jour sans toucher au code.

## Installation locale (~2 Go de RAM)

```bash
git clone https://github.com/papameissa/fullmanny.git && cd fullmanny
make setup     # .env, certificats, /etc/hosts, plateforme, Vault, SSO (~5 min)
make e2e       # vérifie toute la plateforme de bout en bout
make attack    # simulation d'attaques : doivent être bloquées
make zap       # scan OWASP ZAP du site
```

Ouvre ensuite **https://fullmanny.lab**. Le certificat local est auto-signé : accepte l'avertissement.

Le guide pas à pas, avec les résultats attendus et les captures à prendre, est dans [docs/tester.md](docs/tester.md).

## Démonstrations

```bash
make db-roles          # comptes PostgreSQL temporaires créés par Vault
make revoke-db         # incident : tous les comptes supprimés, le site continue
make rotate-secret-id  # nouvelle identité Vault pour le site
make ban-test          # CrowdSec bloque une adresse (403), puis la débloque
make backup            # sauvegarde chiffrée : bases, Vault, configuration
make restore-test      # prouve que la dernière sauvegarde se restaure
make vault-lockdown    # production : clés hors serveur, jeton root détruit
make scan              # rapport de vulnérabilités (Trivy + Nuclei)
```

## Ajouter une autre application

Le socle reste générique : `make add-app NAME=wiki IMAGE=requarks/wiki:2 PORT=3000`. Voir [docs/ajouter-une-application.md](docs/ajouter-une-application.md).

## Mise en production

Sur un serveur gratuit (Oracle Cloud Always Free + DuckDNS), le guide pas à pas est dans [docs/mise-en-ligne.md](docs/mise-en-ligne.md) : `make harden` durcit le serveur, `make preflight` vérifie tout avant l'ouverture (secrets absents de Git, Vault verrouillé, sauvegardes hors du serveur, ports exposés). Le site publie aussi un `/.well-known/security.txt` pour signaler une faille.

Le test d'intrusion manuel à faire avant la mise en ligne est décrit dans [docs/pentest.md](docs/pentest.md).

Terraform crée le VPS, Ansible le durcit et déploie la plateforme ; l'initialisation de Vault reste volontairement manuelle, pour que les clés de descellement soient remises à des personnes. Voir [docs/exploitation.md](docs/exploitation.md).

## Structure

```
compose.yml               socle : Traefik, CrowdSec, Authentik, Vault, Uptime Kuma
apps/fullmanny/           le site et sa base de données
site/                     code du site (Flask), contenu, tests
vault/                    configuration et politiques de Vault
config/                   Traefik et CrowdSec
scripts/                  installation, Vault, SSO, sauvegarde, scans
tests/                    bout en bout, bannissement, OWASP ZAP
infra/                    Terraform et Ansible
.github/workflows/        CI DevSecOps et scan externe hebdomadaire
```

## Auteur

**Papa Meissa Ndiaye**, étudiant en réseau et sécurité informatique (ISI Dakar), fondateur d'AYMEI TECH.
GitHub : [papameissa](https://github.com/papameissa). Licence MIT.
