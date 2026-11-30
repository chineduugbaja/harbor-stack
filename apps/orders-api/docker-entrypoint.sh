#!/bin/sh
# Container entrypoint for orders-api.
#  1. Apply DB migrations under a MySQL advisory lock (safe with N tasks starting).
#  2. Optionally seed demo data (local/staging only).
#  3. exec gunicorn so it replaces the shell and receives SIGTERM from ECS.
set -eu

# One-off admin commands (e.g. `aws ecs run-task` with a command override, see
# RUNBOOK.md) run as-is: no migrations, no web server.
if [ "$#" -gt 0 ]; then
  exec "$@"
fi

# Create/grant the least-privilege app user when admin creds are present (ECS).
if [ -n "${DB_ADMIN_PASSWORD:-}" ]; then
  python manage.py ensure_db_user
fi

if [ "${RUN_MIGRATIONS:-true}" = "true" ]; then
  python manage.py migrate_with_lock --timeout "${MIGRATION_LOCK_TIMEOUT:-300}"
fi

if [ "${SEED_DEMO_DATA:-false}" = "true" ]; then
  python manage.py seed_demo_orders
fi

exec gunicorn orders_api.wsgi:application \
  --bind "0.0.0.0:${PORT:-8000}" \
  --workers "${GUNICORN_WORKERS:-2}" \
  --threads "${GUNICORN_THREADS:-4}" \
  --worker-tmp-dir /tmp \
  --timeout 30 \
  --graceful-timeout 25 \
  --access-logfile - \
  --access-logformat '{"time":"%(t)s","level":"INFO","logger":"access","method":"%(m)s","path":"%(U)s","status":%(s)s,"duration_ms":%(M)s,"request_id":"%({x-amzn-trace-id}i)s"}'
