import sys
import time
from datetime import datetime
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app import create_app, load_projects  # noqa: E402
from db import MessageRepository  # noqa: E402
from status import mask_ip  # noqa: E402
from vault_client import DbCredentials  # noqa: E402


class FakeVault:
    def __init__(self):
        self.logins, self.issued, self._creds = 0, 0, None
        self.on_new_credentials = lambda creds: None

    def login(self):
        self.logins += 1

    def app_config(self):
        return {"flask_secret_key": "test", "crowdsec_bouncer_key": "key"}

    def db_credentials(self):
        if self._creds is None:
            self.issued += 1
            self._creds = DbCredentials(f"v-approle-fullmanny-{self.issued}", "x", "lease", time.time() + 3600)
        return self._creds

    def invalidate(self):
        self._creds = None


class FakeRepo:
    def __init__(self):
        self.rows = []

    def add(self, name, email, body, ip):
        self.rows.append((name, email, body, datetime(2026, 12, 5, 10, 0)))

    def latest(self, limit=100):
        return list(reversed(self.rows))[:limit]


class FakeStatus:
    def snapshot(self):
        return {"vault": {"ok": True, "version": "1.18.0", "db_user": "v-approle-fullmanny…", "ttl_minutes": 59},
                "crowdsec": {"ok": True, "active_bans": 7, "top_scenarios": [("crowdsecurity/http-probing", 7)],
                             "recent": [{"ip": "203.0.x.x", "scenario": "crowdsecurity/http-probing",
                                         "duration": "3h59m"}]},
                "authentik": {"ok": True}, "checked_at": "10:00:00"}


@pytest.fixture
def repo():
    return FakeRepo()


@pytest.fixture
def client(repo):
    app = create_app(vault=FakeVault(), repository=repo, status=FakeStatus(),
                     overrides={"TESTING": True, "SESSION_COOKIE_SECURE": False,
                                "CONTACT_MIN_SECONDS": 0})
    return app.test_client()


def csrf(client):
    client.get("/contact")
    with client.session_transaction() as sess:
        return sess["csrf_token"]


def csrf_token_only(client):
    with client.session_transaction() as sess:
        return sess["csrf_token"]


def send(client, **fields):
    data = {"csrf_token": csrf(client), "name": "Awa Diop", "email": "awa@example.com",
            "message": "Bonjour, je souhaite un audit de mon réseau."}
    data.update(fields)
    return client.post("/contact", data=data)


# --- Pages ------------------------------------------------------------------

@pytest.mark.parametrize("path", ["/", "/projets", "/projets/cyberdefense-lab", "/securite", "/contact", "/health"])
def test_pages_render(client, path):
    assert client.get(path).status_code == 200


def test_unknown_project_is_404(client):
    assert client.get("/projets/inexistant").status_code == 404


def test_every_project_is_complete():
    for p in load_projects():
        assert {"slug", "title", "tagline", "status", "repo", "stack", "problem", "what", "results"} <= p.keys()
        assert p["status"] in ("tested", "in-progress")
        assert p["repo"].startswith("https://github.com/papameissa/")


def test_security_page_shows_live_data(client):
    body = client.get("/securite").data.decode()
    assert "203.0.x.x" in body and "59 min" in body


def test_security_headers(client):
    headers = client.get("/").headers
    assert "default-src 'self'" in headers["Content-Security-Policy"]
    assert headers["X-Content-Type-Options"] == "nosniff"


# --- Contact form -------------------------------------------------------------

def test_contact_message_stored(client, repo):
    response = send(client)
    assert response.status_code == 302
    assert repo.rows and repo.rows[0][0] == "Awa Diop"


def test_contact_requires_csrf(client):
    assert client.post("/contact", data={"name": "x", "email": "a@b.co", "message": "x" * 20}).status_code == 400


def test_contact_validation(client, repo):
    assert send(client, email="pas-un-email").status_code == 422
    assert send(client, message="court").status_code == 422
    assert not repo.rows


def test_contact_honeypot_drops_bots(client, repo):
    send(client, website="http://spam.example")
    assert not repo.rows


def test_contact_too_fast_is_dropped(repo):
    app = create_app(vault=FakeVault(), repository=repo, status=FakeStatus(),
                     overrides={"TESTING": True, "SESSION_COOKIE_SECURE": False, "CONTACT_MIN_SECONDS": 60})
    bot = app.test_client()
    assert send(bot).status_code == 302  # looks like a success to the bot
    assert not repo.rows


def test_contact_without_form_view_is_dropped(client, repo):
    csrf(client)
    with client.session_transaction() as sess:
        sess.pop("form_shown_at")
    client.post("/contact", data={"csrf_token": csrf_token_only(client), "name": "Awa Diop",
                                  "email": "awa@example.com", "message": "Bonjour, un message direct."})
    assert not repo.rows


def test_security_txt(client):
    resp = client.get("/.well-known/security.txt")
    body = resp.get_data(as_text=True)
    assert resp.status_code == 200 and resp.mimetype == "text/plain"
    assert "Contact: http://localhost/contact" in body
    expires = datetime.strptime(body.split("Expires: ")[1].split("\n")[0], "%Y-%m-%dT%H:%M:%SZ")
    assert expires > datetime.now()


def test_contact_rate_limit(client):
    for _ in range(3):
        assert send(client).status_code == 302
    assert send(client).status_code == 429


def test_contact_escapes_html(client, repo):
    send(client, name="<script>alert(1)</script>")
    body = client.get("/admin", headers={"X-authentik-username": "akadmin"}).data.decode()
    assert "<script>alert(1)</script>" not in body
    assert "&lt;script&gt;" in body


# --- Admin --------------------------------------------------------------------

def test_admin_requires_sso_header(client):
    assert client.get("/admin").status_code == 403


def test_admin_lists_messages(client):
    send(client)
    body = client.get("/admin", headers={"X-authentik-username": "akadmin"}).data.decode()
    assert "akadmin" in body and "Awa Diop" in body


# --- Helpers ------------------------------------------------------------------

def test_mask_ip():
    assert mask_ip("203.0.113.66") == "203.0.x.x"
    assert mask_ip("2001:db8::1") == "2001:…"


class OperationalError(Exception):
    pass


def test_repository_recovers_from_revoked_account():
    vault, calls = FakeVault(), []

    class Repo(MessageRepository):
        def _run(self, sql, params=(), fetch=False):
            calls.append(self.secrets.db_credentials().username)
            if len(calls) == 1:
                raise OperationalError("password authentication failed")
            return []

    Repo("db", "fullmanny", vault).latest()
    assert calls == ["v-approle-fullmanny-1", "v-approle-fullmanny-2"]


def test_status_page_never_waits_on_slow_checks():
    import status as status_mod
    from status import SecurityStatus

    s = SecurityStatus(vault=None, vault_addr="", vault_cacert=None, crowdsec_url="",
                       authentik_health_url="", bouncer_key_provider=lambda: "")
    calls = []

    def slow_collect():
        calls.append(1)
        time.sleep(0.3)
        return {"n": len(calls)}

    s._collect = slow_collect
    assert s.snapshot() == {"n": 1}                     # first request: nothing cached, waits once
    s._cache = (time.time() - status_mod.CACHE_SECONDS - 1, {"n": 1})
    started = time.time()
    assert s.snapshot() == {"n": 1}                     # stale: served at once...
    assert time.time() - started < 0.1
    time.sleep(0.5)
    assert s.snapshot() == {"n": 2}                     # ...and refreshed in the background


def test_pages_are_not_cached_and_isolated(client):
    response = client.get("/")
    assert "no-store" in response.headers["Cache-Control"]
    assert response.headers["Cross-Origin-Embedder-Policy"] == "require-corp"
    assert client.get("/static/style.css").headers.get("Cache-Control", "").find("no-store") == -1


def test_security_page_hides_software_versions(client):
    # Exact versions help an attacker pick a matching exploit
    assert "1.18.0" not in client.get("/securite").get_data(as_text=True)
