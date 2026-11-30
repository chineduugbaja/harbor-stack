"""Create/update the least-privilege app MySQL user (idempotent).

Connects as DB_ADMIN_* (RDS master), then CREATE/ALTER USER and GRANT on the
app database only. Runtime queries and migrations use DB_USER/DB_PASSWORD.
No-op when DB_ADMIN_PASSWORD is unset (local compose / tests).
"""

from __future__ import annotations

import os
import re

from django.conf import settings
from django.core.management.base import BaseCommand, CommandError

# DML + DDL on the app schema so entrypoint migrations keep working without a
# separate migrator user. No SUPER / mysql.* / other-database access.
APP_GRANTS = (
    "SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX, DROP, "
    "REFERENCES, CREATE TEMPORARY TABLES, LOCK TABLES"
)

_IDENT = re.compile(r"^[A-Za-z0-9_]+$")


def _ident(value: str, label: str) -> str:
    if not _IDENT.match(value):
        raise CommandError(f"unsafe {label}: {value!r}")
    return value


class Command(BaseCommand):
    help = "Ensure the app MySQL user exists with grants on the app database."

    def handle(self, *args, **options):
        admin_password = os.environ.get("DB_ADMIN_PASSWORD", "")
        if not admin_password:
            self.stdout.write("DB_ADMIN_PASSWORD unset; skipping ensure_db_user")
            return

        if settings.DATABASES["default"]["ENGINE"] != "django.db.backends.mysql":
            self.stdout.write("Not MySQL; skipping ensure_db_user")
            return

        import MySQLdb  # only needed when talking to MySQL

        db = settings.DATABASES["default"]
        app_user = _ident(db.get("USER") or "", "DB_USER")
        app_password = db.get("PASSWORD") or ""
        db_name = _ident(db.get("NAME") or "", "DB_NAME")
        if not app_password:
            raise CommandError("DB_PASSWORD must be set")

        admin_user = _ident(os.environ.get("DB_ADMIN_USER") or "orders_admin", "DB_ADMIN_USER")
        host = db.get("HOST") or "127.0.0.1"
        port = int(db.get("PORT") or 3306)
        options = db.get("OPTIONS") or {}

        connect_kwargs: dict = {
            "host": host,
            "port": port,
            "user": admin_user,
            "passwd": admin_password,
            "connect_timeout": options.get("connect_timeout", 5),
            "charset": options.get("charset", "utf8mb4"),
        }
        ssl = options.get("ssl")
        if ssl:
            connect_kwargs["ssl"] = ssl

        self.stdout.write(f"Ensuring MySQL user {app_user!r} on database {db_name!r}")
        try:
            conn = MySQLdb.connect(**connect_kwargs)
        except MySQLdb.Error as exc:
            raise CommandError(f"admin connect failed: {exc}") from exc

        # Identifiers validated above; password is the only bound parameter.
        try:
            with conn.cursor() as cursor:
                cursor.execute(
                    f"CREATE USER IF NOT EXISTS '{app_user}'@'%%' IDENTIFIED BY %s",
                    (app_password,),
                )
                cursor.execute(
                    f"ALTER USER '{app_user}'@'%%' IDENTIFIED BY %s",
                    (app_password,),
                )
                cursor.execute(
                    f"GRANT {APP_GRANTS} ON `{db_name}`.* TO '{app_user}'@'%'",
                )
                cursor.execute("FLUSH PRIVILEGES")
            conn.commit()
        except MySQLdb.Error as exc:
            raise CommandError(f"ensure_db_user failed: {exc}") from exc
        finally:
            conn.close()

        self.stdout.write(self.style.SUCCESS(f"User {app_user!r} ready"))
