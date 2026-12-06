"""Live security status shown on /securite, read from the platform's own components."""
import json
import ssl
import threading
import time
import urllib.request
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

CACHE_SECONDS = 30


def mask_ip(ip):
    """Show where attacks come from without publishing full addresses."""
    if ":" in ip:
        return ip.split(":")[0] + ":…"
    parts = ip.split(".")
    return ".".join(parts[:2] + ["x", "x"]) if len(parts) == 4 else "?"


class SecurityStatus:
    def __init__(self, vault, vault_addr, vault_cacert, crowdsec_url, authentik_health_url,
                 bouncer_key_provider):
        self.vault = vault
        self.vault_addr = vault_addr
        self.vault_ctx = ssl.create_default_context(cafile=vault_cacert) if vault_cacert else None
        self.crowdsec_url = crowdsec_url
        self.authentik_health_url = authentik_health_url
        self.bouncer_key_provider = bouncer_key_provider
        self._cache = (0.0, None)
        self._lock = threading.Lock()
        self._refreshing = False

    def _get(self, url, headers=None, context=None):
        req = urllib.request.Request(url, headers=headers or {})
        with urllib.request.urlopen(req, timeout=4, context=context) as resp:  # nosec B310 - internal URLs
            return resp.status, resp.read()

    def _vault(self):
        try:
            # 200 = unsealed and active; other codes are returned as HTTP errors
            status, raw = self._get(f"{self.vault_addr}/v1/sys/health", context=self.vault_ctx)
            data = json.loads(raw)
            creds = self.vault.db_credentials()
            return {"ok": status == 200 and not data.get("sealed"), "version": data.get("version"),
                    "db_user": creds.username[:18] + "…", "ttl_minutes": creds.seconds_left() // 60}
        except Exception:
            return {"ok": False}

    def _crowdsec(self):
        try:
            _, raw = self._get(f"{self.crowdsec_url}/v1/decisions",
                               headers={"X-Api-Key": self.bouncer_key_provider()})
            decisions = json.loads(raw or b"null") or []
            scenarios = Counter(d.get("scenario", "manual") for d in decisions)
            recent = [{"ip": mask_ip(d.get("value", "")), "scenario": d.get("scenario", "manual"),
                       "duration": d.get("duration", "")} for d in decisions[:5]]
            return {"ok": True, "active_bans": len(decisions),
                    "top_scenarios": scenarios.most_common(5), "recent": recent}
        except Exception:
            return {"ok": False, "active_bans": 0, "top_scenarios": [], "recent": []}

    def _authentik(self):
        try:
            status, _ = self._get(self.authentik_health_url)
            return {"ok": status in (200, 204)}
        except Exception:
            return {"ok": False}

    def _collect(self):
        # The three checks are independent: run them side by side so the slowest one sets the pace
        with ThreadPoolExecutor(max_workers=3) as pool:
            vault, crowdsec, authentik = (pool.submit(f) for f in (self._vault, self._crowdsec, self._authentik))
            return {"vault": vault.result(), "crowdsec": crowdsec.result(),
                    "authentik": authentik.result(), "checked_at": time.strftime("%H:%M:%S")}

    def _refresh(self):
        try:
            data = self._collect()
            with self._lock:
                self._cache = (time.time(), data)
        finally:
            with self._lock:
                self._refreshing = False

    def snapshot(self):
        """Stale-while-revalidate: visitors get the last snapshot at once, a background thread
        refreshes it. Only the very first request after start waits for the checks."""
        with self._lock:
            stamp, data = self._cache
            stale = data is None or time.time() - stamp > CACHE_SECONDS
            if stale and data is not None and not self._refreshing:
                self._refreshing = True
                threading.Thread(target=self._refresh, daemon=True).start()
        if data is None:
            data = self._collect()
            with self._lock:
                self._cache = (time.time(), data)
        return data
