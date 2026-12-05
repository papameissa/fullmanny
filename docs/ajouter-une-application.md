# Brancher une application sur le socle

Toute application qui tourne dans un conteneur et répond en HTTP peut être branchée. Le socle lui apporte HTTPS, CrowdSec et, si besoin, le SSO. L'application n'a besoin d'aucune modification.

## Cas simple : une image, un port

```bash
make add-app NAME=<nom> IMAGE=<image:version> PORT=<port interne> [ACCESS=public]
make hosts      # en local uniquement
make up
```

- `NAME` devient le sous-domaine : `NAME.<domaine>`.
- `PORT` est le port **dans** le conteneur, pas un port publié sur le serveur.
- `ACCESS=protected` (par défaut) exige une connexion Authentik ; `ACCESS=public` laisse l'accès libre.

Le fichier généré se trouve dans `apps/<nom>/compose.yml`. Il se modifie comme n'importe quel fichier docker compose.

## Cas courant : une application avec base de données et données persistantes

Exemple avec Wiki.js. Après `make add-app NAME=wiki IMAGE=requarks/wiki:2 PORT=3000`, complète `apps/wiki/compose.yml` :

```yaml
services:
  wiki:
    image: requarks/wiki:2
    container_name: app-wiki
    restart: unless-stopped
    environment:
      DB_TYPE: postgres
      DB_HOST: wiki-db
      DB_USER: wiki
      DB_NAME: wiki
      DB_PASS: ${WIKI_DB_PASSWORD}
    networks: [edge, backend]
    depends_on: [wiki-db]
    labels:
      - traefik.enable=true
      - traefik.docker.network=edge
      - traefik.http.routers.wiki.rule=Host(`wiki.${DOMAIN}`)
      - traefik.http.routers.wiki.middlewares=protected@file
      - traefik.http.services.wiki.loadbalancer.server.port=3000

  wiki-db:
    image: postgres:16-alpine
    restart: unless-stopped
    environment:
      POSTGRES_DB: wiki
      POSTGRES_USER: wiki
      POSTGRES_PASSWORD: ${WIKI_DB_PASSWORD}
    volumes:
      - ./apps-data/wiki-db:/var/lib/postgresql/data
    networks: [backend]
```

Puis ajoute `WIKI_DB_PASSWORD=$(openssl rand -hex 24)` dans `.env`.

Règles à respecter :

1. **La base de données reste sur le réseau `backend`**, jamais sur `edge` : elle n'est pas joignable depuis Traefik.
2. **Les données vont dans `apps-data/`** : ce dossier est inclus automatiquement dans la sauvegarde.
3. **Aucun `ports:`** : tout passe par Traefik.
4. **Les secrets vont dans `.env`**, jamais dans le fichier compose.
5. Avec plusieurs réseaux, garde le label `traefik.docker.network=edge`.

## Retirer une application

```bash
make remove-app NAME=wiki
```

Les données de `apps-data/<nom>` sont conservées : supprime-les à la main si besoin.

## Superviser la nouvelle application

Dans Uptime Kuma (`status.<domaine>`), ajoute une sonde **HTTP(s)** sur `https://<nom>.<domaine>`. Pour une application protégée, accepte les codes 200 à 399 : la redirection vers la page de connexion prouve que le service répond.
