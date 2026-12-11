SHELL := /bin/bash
-include .env
export

APPS    := $(filter-out apps/_template/compose.yml,$(wildcard apps/*/compose.yml))
COMPOSE := docker compose -f compose.yml $(foreach f,$(APPS),-f $(f))

.PHONY: help setup env tls config up sso down ps logs hosts add-app remove-app ban-test harden preflight \
        vault-init vault-configure vault-lockdown vault-breakglass vault-unseal vault-status db-roles revoke-db \
        rotate-secret-id backup restore-test scan e2e attack zap test clean

help: ## Show this help
	@grep -E '^[a-z0-9-]+:.*## ' Makefile | awk -F':.*## ' '{printf "  make %-12s %s\n", $$1, $$2}'

setup: env tls hosts up vault-init vault-configure sso ## Local install from scratch, then run make e2e

env: ## Generate .env with random secrets (MODE=local by default)
	@if [ -f .env ]; then echo ".env already exists"; else \
	  { echo "MODE=$${MODE:-local}"; \
	    echo "DOMAIN=$${DOMAIN:-fullmanny.lab}"; \
	    echo "ACME_EMAIL=$${ACME_EMAIL:-}"; \
	    echo "AUTHENTIK_SECRET_KEY=$$(openssl rand -base64 48 | tr -d '\n/+=')"; \
	    echo "AUTHENTIK_PG_PASSWORD=$$(openssl rand -hex 24)"; \
	    echo "AUTHENTIK_BOOTSTRAP_EMAIL=$${ADMIN_EMAIL:-admin@example.com}"; \
	    echo "AUTHENTIK_BOOTSTRAP_PASSWORD=$$(openssl rand -base64 18 | tr -d '\n/+=')"; \
	    echo "AUTHENTIK_BOOTSTRAP_TOKEN=$$(openssl rand -hex 32)"; \
	    echo "CROWDSEC_BOUNCER_KEY=$$(openssl rand -hex 32)"; \
	    echo "FULLMANNY_PG_PASSWORD=$$(openssl rand -hex 24)"; \
	    echo "FULLMANNY_VAULT_DB_PASSWORD=$$(openssl rand -hex 24)"; \
	    echo "RESTIC_PASSWORD=$$(openssl rand -base64 24 | tr -d '\n/+=')"; \
	    echo "RESTIC_REPOSITORY="; } > .env; \
	  chmod 600 .env; echo ".env created. Keep RESTIC_PASSWORD safe: without it, backups cannot be restored."; fi

tls: ## Internal CA and Vault TLS certificate
	@bash scripts/gen-tls.sh

config: ## Render the Traefik static configuration for the current MODE
	@python3 scripts/render.py

up: config ## Start or update the stack and every app in apps/
	@[ -f secrets/tls/ca.crt ] || { echo "Run make tls first"; exit 1; }
	@mkdir -p backups apps-data
	$(COMPOSE) up -d --build --remove-orphans
	@echo "Started. Authentik needs 1-2 minutes on first boot."

vault-init: ## Initialise and unseal Vault (first time only)
	@bash scripts/vault-init.sh

vault-configure: ## Configure Vault for the site (audit, KV, PostgreSQL, AppRole)
	@set -a; . ./.env; set +a; bash scripts/vault-configure.sh

vault-lockdown: ## Production: keys off the server, root token destroyed, admin login
	@bash scripts/vault-lockdown.sh

vault-breakglass: ## Lost admin password: 3 key holders reset it (temporary root token, revoked at once)
	@bash scripts/vault-breakglass.sh

vault-unseal: ## Unseal Vault after a restart
	@bash scripts/vault-ops.sh unseal

vault-status: ## Show Vault status
	@bash scripts/vault-ops.sh status

db-roles: ## Short-lived database accounts created by Vault
	@bash scripts/vault-ops.sh db-roles

revoke-db: ## Incident response: drop every database account issued to the site
	@bash scripts/vault-ops.sh revoke-db

rotate-secret-id: ## Rotate the site's AppRole secret_id
	@bash scripts/vault-ops.sh rotate-secret-id

sso: ## Configure Authentik SSO (run once after the first make up)
	@python3 scripts/authentik-setup.py

down: ## Stop the stack (data is kept)
	$(COMPOSE) down

ps: ## Show container status
	@$(COMPOSE) ps --format 'table {{.Name}}\t{{.Status}}'

logs: ## Follow logs (SERVICE=traefik to filter)
	$(COMPOSE) logs -f --tail 50 $(SERVICE)

hosts: ## Local mode: map every hostname to 127.0.0.1
	@bash scripts/hosts.sh

add-app: ## Plug an app: NAME=wiki IMAGE=requarks/wiki:2 PORT=3000 [ACCESS=public]
	@bash scripts/add-app.sh "$(NAME)" "$(IMAGE)" "$(PORT)" "$(or $(ACCESS),protected)"

remove-app: ## Unplug an app: NAME=wiki
	@[ -n "$(NAME)" ] && [ -d "apps/$(NAME)" ] || { echo "Usage: make remove-app NAME=..."; exit 1; }
	docker rm -f "app-$(NAME)" >/dev/null 2>&1 || true
	rm -rf "apps/$(NAME)"
	@echo "apps/$(NAME) removed."

ban-test: ## Prove the CrowdSec bouncer works (bans then unbans this host)
	@bash tests/ban-test.sh

harden: ## Production server: SSH keys only, automatic updates, host firewall (run with sudo)
	@bash scripts/harden-host.sh

preflight: ## Production: checks before going online (secrets out of Git, Vault locked down, ports)
	@bash scripts/preflight.sh

backup: ## Encrypted backup with restic (local folder or S3)
	@bash scripts/backup.sh

restore-test: ## Prove the latest backup restores (throwaway database)
	@bash scripts/restore-test.sh

scan: ## Weekly vulnerability report (Trivy + Nuclei)
	@bash scripts/scan.sh

e2e: ## End-to-end tests (TLS, headers, SSO, CrowdSec, Vault, site)
	@bash tests/e2e.sh

attack: ## Attack simulation: SQLi, XSS, traversal must be blocked
	@bash tests/attack.sh

zap: ## OWASP ZAP baseline scan of the public site
	@bash tests/zap.sh

test: ## Unit tests of the site
	cd site && python3 -m pytest -q

clean: ## Remove containers AND data volumes
	$(COMPOSE) down -v
	sudo rm -rf generated secrets apps-data backups
