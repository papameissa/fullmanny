"""Vault access: AppRole identity, static secrets and short-lived database credentials.

The site knows no password in advance: it logs in with its AppRole and asks Vault
for what it needs, when it needs it.
"""
import os
import threading
import time
from dataclasses import dataclass

RENEW_MARGIN_SECONDS = 300  # request new credentials 5 minutes before they expire


@dataclass
class DbCredentials:
    username: str
    password: str
    lease_id: str
    expires_at: float

    def seconds_left(self):
        return max(0, int(self.expires_at - time.time()))


class VaultSecrets:
    def __init__(self, addr, role_id_file, secret_id_file, cacert,
                 kv_path="fullmanny", db_role="fullmanny-app", client=None):
        self.addr = addr
        self.role_id_file = role_id_file
        self.secret_id_file = secret_id_file
        self.cacert = cacert
        self.kv_path = kv_path
        self.db_role = db_role
        self._client = client
        self._creds = None
        self._lock = threading.Lock()

    @classmethod
    def from_env(cls):
        return cls(
            addr=os.environ["VAULT_ADDR"],
            role_id_file=os.environ["VAULT_ROLE_ID_FILE"],
            secret_id_file=os.environ["VAULT_SECRET_ID_FILE"],
            cacert=os.environ.get("VAULT_CACERT", True),
        )

    @property
    def client(self):
        if self._client is None:
            import hvac  # lazy import: unit tests do not need it
            self._client = hvac.Client(url=self.addr, verify=self.cacert)
        return self._client

    def login(self):
        with open(self.role_id_file, encoding="utf-8") as f:
            role_id = f.read().strip()
        with open(self.secret_id_file, encoding="utf-8") as f:
            secret_id = f.read().strip()
        self.client.auth.approle.login(role_id=role_id, secret_id=secret_id)

    def _call(self, func):
        """Run a Vault call; if the token expired, log in again once."""
        try:
            return func()
        except Exception as err:  # hvac.exceptions.Forbidden / Unauthorized
            if type(err).__name__ not in ("Forbidden", "Unauthorized"):
                raise
            self.login()
            return func()

    def app_config(self):
        resp = self._call(lambda: self.client.secrets.kv.v2.read_secret_version(
            path=self.kv_path, mount_point="secret", raise_on_deleted_version=True))
        return resp["data"]["data"]

    def db_credentials(self):
        with self._lock:
            if self._creds is None or self._creds.seconds_left() < RENEW_MARGIN_SECONDS:
                resp = self._call(lambda: self.client.secrets.database.generate_credentials(
                    name=self.db_role, mount_point="database"))
                self._creds = DbCredentials(
                    username=resp["data"]["username"],
                    password=resp["data"]["password"],
                    lease_id=resp["lease_id"],
                    expires_at=time.time() + resp["lease_duration"],
                )
                self.on_new_credentials(self._creds)
            return self._creds

    def invalidate(self):
        """Forget the current credentials (e.g. revoked by operations)."""
        with self._lock:
            self._creds = None

    def on_new_credentials(self, creds):  # replaced by the app to log the event
        pass
