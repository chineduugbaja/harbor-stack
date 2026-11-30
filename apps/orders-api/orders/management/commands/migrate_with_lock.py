"""Run `migrate` while holding a MySQL advisory lock.

Every orders-api task runs migrations on start-up (see docker-entrypoint.sh).
During a rolling deploy ECS starts several new tasks at once, so without a lock
two tasks could apply the same migration concurrently. GET_LOCK serialises them:
the first task migrates, the others wait, then find nothing to do.

Migrations must stay backward compatible with the previous release
(expand/contract) so that rolling back the image never needs a schema rollback.
See RUNBOOK.md.
"""

from django.core.management import call_command
from django.core.management.base import BaseCommand, CommandError
from django.db import connection

LOCK_NAME = "orders-api:migrate"


class Command(BaseCommand):
    help = "Apply migrations under a MySQL advisory lock (no-op lock on other engines)."

    def add_arguments(self, parser):
        parser.add_argument("--timeout", type=int, default=300, help="Seconds to wait for the lock.")

    def handle(self, *args, timeout: int, **options):
        if connection.vendor != "mysql":
            call_command("migrate", interactive=False, verbosity=options["verbosity"])
            return

        with connection.cursor() as cursor:
            cursor.execute("SELECT GET_LOCK(%s, %s)", [LOCK_NAME, timeout])
            (acquired,) = cursor.fetchone()
            if acquired != 1:
                raise CommandError(f"Could not acquire migration lock within {timeout}s")
            self.stdout.write("Acquired migration lock")
            try:
                call_command("migrate", interactive=False, verbosity=options["verbosity"])
            finally:
                cursor.execute("SELECT RELEASE_LOCK(%s)", [LOCK_NAME])
                self.stdout.write("Released migration lock")
