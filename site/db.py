"""Contact messages stored in PostgreSQL with credentials issued by Vault."""

RETRYABLE = ("OperationalError", "InsufficientPrivilege")


class MessageRepository:
    def __init__(self, host, dbname, secrets):
        self.host = host
        self.dbname = dbname
        self.secrets = secrets

    def _run(self, sql, params=(), fetch=False):
        import psycopg  # lazy import: unit tests do not need it

        creds = self.secrets.db_credentials()
        with psycopg.connect(host=self.host, dbname=self.dbname, user=creds.username,
                             password=creds.password, connect_timeout=5) as conn:
            with conn.cursor() as cur:
                cur.execute(sql, params)
                return cur.fetchall() if fetch else None

    def _with_retry(self, *args, **kwargs):
        try:
            return self._run(*args, **kwargs)
        except Exception as err:
            # Account revoked or expired: ask Vault for a new one, once
            if type(err).__name__ not in RETRYABLE:
                raise
            self.secrets.invalidate()
            return self._run(*args, **kwargs)

    def add(self, name, email, body, source_ip):
        self._with_retry(
            "INSERT INTO messages (name, email, body, source_ip) VALUES (%s, %s, %s, %s)",
            (name, email, body, source_ip))

    def latest(self, limit=100):
        return self._with_retry(
            "SELECT name, email, body, created_at FROM messages ORDER BY created_at DESC LIMIT %s",
            (limit,), fetch=True)
