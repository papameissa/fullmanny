#!/usr/bin/env python3
"""Render generated/traefik.yml from its template and .env (local or prod mode)."""
import os
import sys
from pathlib import Path
from string import Template

ROOT = Path(__file__).resolve().parents[1]
CROWDSEC_PLUGIN_VERSION = "v1.8.2"


def load_env(path):
    env = {}
    for line in path.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            key, value = line.split("=", 1)
            env[key] = value
    return env


def main():
    env_file = ROOT / ".env"
    if not env_file.exists():
        sys.exit("Missing .env: run make env")
    env = {**load_env(env_file), **os.environ}
    mode = env.get("MODE", "local")

    if mode == "prod":
        if not env.get("ACME_EMAIL"):
            sys.exit("ACME_EMAIL is required in prod mode")
        tls_block = "\n        certResolver: le"
        acme_block = (
            "certificatesResolvers:\n"
            "  le:\n"
            "    acme:\n"
            f"      email: {env['ACME_EMAIL']}\n"
            "      storage: /acme/acme.json\n"
            "      httpChallenge:\n"
            "        entryPoint: web\n"
        )
    else:
        # Local mode: Traefik's self-signed default certificate
        tls_block = "{}"
        acme_block = ""

    template = Template((ROOT / "config/traefik/traefik.yml.tpl").read_text())
    output = template.substitute(TLS_BLOCK=tls_block, ACME_BLOCK=acme_block,
                                 CROWDSEC_PLUGIN_VERSION=CROWDSEC_PLUGIN_VERSION)
    out = ROOT / "generated/traefik.yml"
    out.parent.mkdir(exist_ok=True)
    out.write_text(output)
    print(f"generated/traefik.yml rendered ({mode} mode)")


if __name__ == "__main__":
    main()
