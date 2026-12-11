# Mise en ligne gratuite : Oracle Cloud + DuckDNS

Ce guide met Fullmanny en ligne sur un serveur gratuit, avec un nom de domaine gratuit et des certificats Let's Encrypt. Une adresse IP publique est scannée par des robots dans les minutes qui suivent sa mise en ligne : chaque étape de sécurité ci-dessous se fait **avant** d'ouvrir le site.

## 1. Le serveur

1. Créez un compte Oracle Cloud **Always Free**. Une carte bancaire est demandée pour la vérification ; ne passez pas au paiement à l'usage. Choisissez bien la région : elle ne se change plus.
2. Créez une instance **Ubuntu 24.04**, forme `VM.Standard.A1.Flex` (ARM), 2 OCPU et 12 Go, avec votre clé SSH publique. En cas de « Out of capacity », réessayez plus tard.
3. Dans la *Security List* du réseau (VCN), autorisez en entrée les ports TCP **80** et **443**. Limitez le port 22 à votre IP si elle est fixe.

## 2. Le nom de domaine

Sur [duckdns.org](https://www.duckdns.org), créez un sous-domaine (par exemple `fullmanny.duckdns.org`) et donnez-lui l'IP publique de l'instance. Les noms `auth.`, `status.` et `www.` pointent automatiquement vers la même adresse.

## 3. Durcir le serveur

```bash
ssh ubuntu@IP_DU_SERVEUR
curl -fsSL https://get.docker.com | sudo sh && sudo usermod -aG docker $USER
sudo apt install -y git make python3
git clone https://github.com/papameissa/fullmanny && cd fullmanny
sudo make harden
```

`make harden` impose la connexion SSH par clé, interdit la connexion root, active les mises à jour de sécurité automatiques et ouvre les ports 80 et 443 dans le pare-feu de l'image Oracle, qui les bloque par défaut. Avant de fermer la session, ouvrez-en une seconde pour vérifier que la connexion par clé fonctionne. Déconnectez-vous puis reconnectez-vous pour que le groupe `docker` soit pris en compte.

## 4. Installer la plateforme

```bash
MODE=prod DOMAIN=fullmanny.duckdns.org ACME_EMAIL=vous@exemple.com ADMIN_EMAIL=vous@exemple.com make env
make tls up vault-init vault-configure sso
```

Ne lancez pas `make hosts`, réservé au mode local. Ensuite :

1. Connectez-vous à `https://auth.fullmanny.duckdns.org` avec `akadmin`, **changez le mot de passe initial** et enrôlez la double authentification.
2. Configurez les sauvegardes hors du serveur : `RESTIC_REPOSITORY` dans `.env` (par exemple un bucket Oracle Object Storage compatible S3), puis `make backup restore-test`.
3. Lancez `make e2e`, puis `make vault-lockdown` : notez les 5 clés de descellement **hors du serveur**, jamais en photo.

## 5. Vérifier avant d'annoncer

```bash
make preflight
```

Le script ne modifie rien. Il échoue si un secret est suivi par Git ou présent dans l'historique, si le mode n'est pas `prod`, ou si un port inattendu écoute publiquement. Il avertit si Vault n'est pas verrouillé, si les sauvegardes restent sur le serveur ou si SSH n'est pas durci.

## 6. Après la mise en ligne

- `docker exec crowdsec cscli metrics` et `docker exec crowdsec cscli decisions list` : attaques détectées et adresses bannies.
- `make scan` chaque semaine, `make backup restore-test` régulièrement.
- Après un redémarrage du serveur : `make vault-unseal` (3 clés sur 5).
