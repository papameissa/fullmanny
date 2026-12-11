"""Fullmanny: portfolio site running on the security platform it showcases.

No secret lives in the code, the image or the environment: the site logs in to Vault
with its AppRole, reads its configuration and gets short-lived database credentials.
"""
import hmac
import json
import logging
import os
import re
import secrets
import sys
import threading
import time
from collections import defaultdict, deque
from datetime import datetime, timedelta, timezone
from pathlib import Path

import yaml
from flask import Flask, abort, flash, jsonify, redirect, render_template, request, session, url_for
from werkzeug.middleware.proxy_fix import ProxyFix

BASE_DIR = Path(__file__).resolve().parent
EMAIL_RE = re.compile(r"^[^@\s]{1,64}@[^@\s]{1,120}\.[a-zA-Z]{2,}$")

SECURITY_HEADERS = {
    "Content-Security-Policy": ("default-src 'self'; img-src 'self' data:; object-src 'none'; "
                                "base-uri 'self'; form-action 'self'; frame-ancestors 'none'"),
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "strict-origin-when-cross-origin",
    "Cross-Origin-Opener-Policy": "same-origin",
    # Every resource is served by the site itself (CSP default-src 'self'), so cross-origin isolation costs nothing
    "Cross-Origin-Embedder-Policy": "require-corp",
    "Cross-Origin-Resource-Policy": "same-origin",
}


class EcsJsonFormatter(logging.Formatter):
    def format(self, record):
        doc = {"@timestamp": datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z"),
               "log": {"level": record.levelname.lower()}, "message": record.getMessage(),
               "service": {"name": "fullmanny"}}
        doc.update(getattr(record, "ecs", {}))
        return json.dumps(doc, ensure_ascii=False)


def build_logger():
    logger = logging.getLogger("fullmanny")
    logger.setLevel(logging.INFO)
    logger.propagate = False
    if not logger.handlers:
        handler = logging.StreamHandler(sys.stdout)
        handler.setFormatter(EcsJsonFormatter())
        logger.addHandler(handler)
    return logger


class RateLimiter:
    """At most `limit` actions per IP within `window` seconds."""

    def __init__(self, limit, window):
        self.limit, self.window = limit, window
        self._hits = defaultdict(deque)
        self._lock = threading.Lock()

    def allow(self, ip):
        with self._lock:
            now = time.monotonic()
            hits = self._hits[ip]
            while hits and now - hits[0] > self.window:
                hits.popleft()
            if len(hits) >= self.limit:
                return False
            hits.append(now)
            return True


def load_projects(path=BASE_DIR / "content/projects.yml"):
    with open(path, encoding="utf-8") as f:
        return yaml.safe_load(f)


def load_config_from_vault(vault, logger, attempts=30, delay=2):
    """Vault may still be sealed when the container starts: wait, then fail cleanly."""
    for attempt in range(1, attempts + 1):
        try:
            vault.login()
            return vault.app_config()
        except Exception as err:
            logger.warning("Vault unavailable (attempt %s/%s): %s", attempt, attempts, type(err).__name__)
            time.sleep(delay)
    raise SystemExit("Cannot reach Vault: is it unsealed? (make vault-unseal)")


def create_app(vault=None, repository=None, status=None, overrides=None):
    logger = build_logger()

    if vault is None:
        from vault_client import VaultSecrets
        vault = VaultSecrets.from_env()
    if repository is None:
        from db import MessageRepository
        repository = MessageRepository(os.environ.get("DB_HOST", "fullmanny-db"),
                                       os.environ.get("DB_NAME", "fullmanny"), vault)

    vault.on_new_credentials = lambda creds: logger.info(
        "New PostgreSQL credentials issued by Vault",
        extra={"ecs": {"event": {"action": "db_credentials_issued", "category": ["iam"]},
                       "user": {"name": creds.username}}})
    config = load_config_from_vault(vault, logger)

    if status is None:
        from status import SecurityStatus
        status = SecurityStatus(
            vault, os.environ["VAULT_ADDR"], os.environ.get("VAULT_CACERT"),
            os.environ.get("CROWDSEC_LAPI", "http://crowdsec:8080"),
            os.environ.get("AUTHENTIK_HEALTH", "http://authentik-server:9000/-/health/live/"),
            bouncer_key_provider=lambda: vault.app_config()["crowdsec_bouncer_key"])

    app = Flask(__name__)
    # Only Traefik can reach the container, so its X-Forwarded-* headers are trusted
    app.wsgi_app = ProxyFix(app.wsgi_app, x_for=1, x_proto=1, x_host=1)
    app.config.update(SECRET_KEY=config["flask_secret_key"], SESSION_COOKIE_HTTPONLY=True,
                      SESSION_COOKIE_SAMESITE="Lax", SESSION_COOKIE_SECURE=True,
                      MAX_CONTENT_LENGTH=16 * 1024,
                      # Humans need more than a few seconds to write a message; scripts post instantly
                      CONTACT_MIN_SECONDS=3)
    app.config.update(overrides or {})

    projects = load_projects()
    by_slug = {p["slug"]: p for p in projects}
    contact_limiter = RateLimiter(limit=3, window=600)

    def log_event(message, action, outcome, level=logging.INFO, **extra):
        ecs = {"event": {"action": action, "outcome": outcome}, "source": {"ip": request.remote_addr},
               "url": {"path": request.path}}
        ecs.update(extra)
        logger.log(level, message, extra={"ecs": ecs})

    @app.context_processor
    def inject():
        return {"csrf_token": lambda: session.get("csrf_token", ""), "year": datetime.now().year}

    @app.before_request
    def ensure_csrf():
        if request.endpoint not in ("health", "static") and "csrf_token" not in session:
            session["csrf_token"] = secrets.token_urlsafe(32)

    @app.after_request
    def headers(response):
        for name, value in SECURITY_HEADERS.items():
            response.headers.setdefault(name, value)
        # Pages carry a session cookie and live data: never store them in shared or browser caches.
        # Static files (CSS) keep Flask's default caching.
        if request.endpoint != "static":
            response.headers["Cache-Control"] = "no-store, no-cache, must-revalidate"
        return response

    @app.errorhandler(404)
    def not_found(_):
        return render_template("404.html"), 404

    @app.route("/health")
    def health():
        return jsonify(status="ok")

    @app.route("/")
    def index():
        return render_template("index.html", projects=projects[:3], live=status.snapshot())

    @app.route("/projets")
    def project_list():
        return render_template("projects.html", projects=projects)

    @app.route("/projets/<slug>")
    def project_detail(slug):
        project = by_slug.get(slug)
        if project is None:
            abort(404)
        return render_template("project.html", project=project)

    @app.route("/securite")
    def security():
        return render_template("security.html", live=status.snapshot())

    @app.route("/contact", methods=["GET", "POST"])
    def contact():
        if request.method == "GET":
            # Signed session cookie: a bot cannot backdate this timestamp
            session["form_shown_at"] = time.time()
            return render_template("contact.html", form={})
        sent = request.form.get("csrf_token", "").encode()
        if not sent or not hmac.compare_digest(sent, session.get("csrf_token", "").encode()):
            abort(400)
        form = {k: request.form.get(k, "").strip() for k in ("name", "email", "message")}
        shown_at = session.get("form_shown_at")
        too_fast = shown_at is None or time.time() - shown_at < app.config["CONTACT_MIN_SECONDS"]
        # Hidden field only bots fill in, or a form posted faster than a human can type.
        # The redirect looks like a success so the bot learns nothing.
        if request.form.get("website") or too_fast:
            reason = "honeypot" if request.form.get("website") else "too fast"
            log_event(f"Contact form spam trapped ({reason})", "contact_spam", "failure", logging.WARNING)
            return redirect(url_for("contact"))
        errors = []
        if not 2 <= len(form["name"]) <= 80:
            errors.append("Le nom doit contenir entre 2 et 80 caractères.")
        if not EMAIL_RE.match(form["email"]):
            errors.append("L'adresse e-mail n'est pas valide.")
        if not 10 <= len(form["message"]) <= 2000:
            errors.append("Le message doit contenir entre 10 et 2000 caractères.")
        if errors:
            return render_template("contact.html", form=form, errors=errors), 422
        if not contact_limiter.allow(request.remote_addr):
            log_event("Contact form rate limited", "contact_rate_limited", "failure", logging.WARNING)
            return render_template("contact.html", form=form,
                                   errors=["Trop de messages envoyés. Réessayez dans quelques minutes."]), 429
        repository.add(form["name"], form["email"], form["message"], request.remote_addr)
        log_event("Contact message stored", "contact_message", "success")
        flash("Merci, votre message a bien été envoyé.")
        return redirect(url_for("contact"))

    @app.route("/.well-known/security.txt")
    def security_txt():
        # RFC 9116: tells researchers how to report a flaw; Expires is rolled forward on every request
        expires = datetime.now(timezone.utc).replace(microsecond=0) + timedelta(days=180)
        body = (f"Contact: {url_for('contact', _external=True)}\n"
                f"Expires: {expires.isoformat().replace('+00:00', 'Z')}\n"
                "Preferred-Languages: fr, en\n"
                f"Canonical: {url_for('security_txt', _external=True)}\n")
        return body, 200, {"Content-Type": "text/plain; charset=utf-8"}

    @app.route("/admin")
    def admin():
        # Traefik only forwards /admin after Authentik login, and sets this header itself
        user = request.headers.get("X-authentik-username")
        if not user:
            abort(403)
        log_event("Admin area opened", "admin_access", "success", user={"name": user})
        return render_template("admin.html", messages=repository.latest(), user=user,
                               live=status.snapshot())

    return app


if os.environ.get("VAULT_ADDR"):
    app = create_app()  # gunicorn entry point: app:app
