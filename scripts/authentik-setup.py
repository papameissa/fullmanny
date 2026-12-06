#!/usr/bin/env python3
"""Configure Authentik domain-level forward auth through its REST API (idempotent).

Creates one proxy provider in forward_domain mode, binds it to an application and to the
embedded outpost. Every app using the `protected` chain is then covered by a single SSO session.
"""
import json
import os
import ssl
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROVIDER_NAME = "Domain forward auth"
APP_SLUG = "secure-stack"
EMBEDDED = "goauthentik.io/outposts/embedded"


def load_env():
    env = {}
    for line in (ROOT / ".env").read_text().splitlines():
        if "=" in line and not line.lstrip().startswith("#"):
            key, value = line.split("=", 1)
            env[key.strip()] = value.strip()
    return {**env, **os.environ}


ENV = load_env()
DOMAIN = ENV["DOMAIN"]
BASE = f"https://auth.{DOMAIN}/api/v3"
HEADERS = {"Authorization": f"Bearer {ENV['AUTHENTIK_BOOTSTRAP_TOKEN']}",
           "Content-Type": "application/json", "Accept": "application/json"}
# Local mode uses Traefik's self-signed certificate
CTX = ssl._create_unverified_context() if ENV.get("MODE", "local") != "prod" else None  # nosec B323


def api(method, path, body=None):
    req = urllib.request.Request(BASE + path, method=method, headers=HEADERS,
                                 data=json.dumps(body).encode() if body is not None else None)
    with urllib.request.urlopen(req, context=CTX, timeout=90) as resp:  # nosec B310  (first boot on 4 GB RAM is slow)
        raw = resp.read()
        return json.loads(raw) if raw else {}


def wait_ready(timeout=300):
    print(f"Waiting for Authentik at https://auth.{DOMAIN} ...")
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            api("GET", "/core/users/me/")
            return
        except (urllib.error.URLError, ConnectionError, TimeoutError):
            time.sleep(5)
    sys.exit("Authentik did not become ready (check: docker compose logs authentik-server)")


def flow_pk(slug):
    results = api("GET", f"/flows/instances/?slug={slug}")["results"]
    if not results:
        sys.exit(f"Flow '{slug}' not found")
    return results[0]["pk"]


def main():
    wait_ready()

    providers = api("GET", "/providers/proxy/?search=" + PROVIDER_NAME.replace(" ", "%20"))["results"]
    provider = next((p for p in providers if p["name"] == PROVIDER_NAME), None)
    if provider:
        print("1/3 Proxy provider already exists")
    else:
        provider = api("POST", "/providers/proxy/", {
            "name": PROVIDER_NAME,
            "mode": "forward_domain",
            "external_host": f"https://auth.{DOMAIN}",
            "cookie_domain": DOMAIN,
            "authorization_flow": flow_pk("default-provider-authorization-implicit-consent"),
            "invalidation_flow": flow_pk("default-provider-invalidation-flow"),
            "access_token_validity": "hours=8",
        })
        print("1/3 Proxy provider created (forward auth, domain level)")

    if api("GET", f"/core/applications/?slug={APP_SLUG}")["results"]:
        print("2/3 Application already exists")
    else:
        api("POST", "/core/applications/", {"name": "Secure Stack", "slug": APP_SLUG,
                                             "provider": provider["pk"]})
        print("2/3 Application created")

    outposts = api("GET", "/outposts/instances/")["results"]
    outpost = next((o for o in outposts if o.get("managed") == EMBEDDED), None)
    if outpost is None:
        sys.exit("Embedded outpost not found")
    config = dict(outpost.get("config") or {})
    config["authentik_host"] = f"https://auth.{DOMAIN}"
    providers_ids = sorted(set(outpost.get("providers", [])) | {provider["pk"]})
    api("PATCH", f"/outposts/instances/{outpost['pk']}/", {"providers": providers_ids, "config": config})
    print("3/3 Embedded outpost bound to the provider")

    print(f"\nSSO ready: log in at https://auth.{DOMAIN} as akadmin "
          f"(password: AUTHENTIK_BOOTSTRAP_PASSWORD in .env), then enrol MFA.")


if __name__ == "__main__":
    main()
