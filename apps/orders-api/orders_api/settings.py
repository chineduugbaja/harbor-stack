"""Django settings for orders-api.

All configuration comes from environment variables (12-factor). Nothing secret
has a usable default: in ECS the DB password and SECRET_KEY are injected from
AWS Secrets Manager at task start; locally docker-compose provides throwaway
values.
"""

import os
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent


def env_bool(name: str, default: bool = False) -> bool:
    return os.environ.get(name, str(default)).strip().lower() in {"1", "true", "yes", "on"}


DEBUG = env_bool("DJANGO_DEBUG", False)

SECRET_KEY = os.environ.get("DJANGO_SECRET_KEY", "")
if not SECRET_KEY:
    if DEBUG or os.environ.get("DJANGO_TESTING") == "1":
        SECRET_KEY = "insecure-local-only-key"  # noqa: S105 - never used outside dev/test
    else:
        raise RuntimeError("DJANGO_SECRET_KEY must be set when DJANGO_DEBUG is off")

# Only the public hostname is allowed. ALB health checks use the task IP as the
# Host header, so /health is answered by HealthCheckMiddleware *before* Django's
# host validation runs (see orders/middleware.py) instead of widening this list.
ALLOWED_HOSTS = [
    h.strip() for h in os.environ.get("DJANGO_ALLOWED_HOSTS", "localhost,127.0.0.1").split(",") if h.strip()
]

INSTALLED_APPS = [
    "django.contrib.contenttypes",
    "orders",
]

MIDDLEWARE = [
    "orders.middleware.HealthCheckMiddleware",
    "django.middleware.security.SecurityMiddleware",
    "django.middleware.common.CommonMiddleware",
]

ROOT_URLCONF = "orders_api.urls"
WSGI_APPLICATION = "orders_api.wsgi.application"
APPEND_SLASH = False

# TLS is terminated at the ALB; trust its X-Forwarded-Proto header.
SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
SECURE_CONTENT_TYPE_NOSNIFF = True

DB_ENGINE = os.environ.get("DB_ENGINE", "mysql")

if DB_ENGINE == "sqlite":
    DATABASES = {
        "default": {
            "ENGINE": "django.db.backends.sqlite3",
            "NAME": os.environ.get("DB_NAME", ":memory:"),
        }
    }
else:
    _db_options: dict = {"charset": "utf8mb4", "connect_timeout": 5}
    # RDS enforces TLS (require_secure_transport=ON). When a CA bundle is
    # provided we verify the server identity; otherwise TLS is still
    # negotiated if available (local MySQL).
    _ssl_ca = os.environ.get("DB_SSL_CA")
    if _ssl_ca:
        _db_options["ssl"] = {"ca": _ssl_ca}
        _db_options["ssl_mode"] = "VERIFY_IDENTITY"
    else:
        _db_options["ssl_mode"] = os.environ.get("DB_SSL_MODE", "PREFERRED")

    DATABASES = {
        "default": {
            "ENGINE": "django.db.backends.mysql",
            "HOST": os.environ.get("DB_HOST", "127.0.0.1"),
            "PORT": os.environ.get("DB_PORT", "3306"),
            "NAME": os.environ.get("DB_NAME", "orders"),
            "USER": os.environ.get("DB_USER", "orders"),
            "PASSWORD": os.environ.get("DB_PASSWORD", ""),
            "CONN_MAX_AGE": int(os.environ.get("DB_CONN_MAX_AGE", "60")),
            "CONN_HEALTH_CHECKS": True,
            "OPTIONS": _db_options,
        }
    }

DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"
USE_TZ = True
TIME_ZONE = "UTC"

# Structured, single-line JSON logs to stdout -> CloudWatch Logs via awslogs.
LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "formatters": {
        "json": {
            "format": '{"time":"%(asctime)s","level":"%(levelname)s","logger":"%(name)s","message":"%(message)s"}',
        }
    },
    "handlers": {"stdout": {"class": "logging.StreamHandler", "formatter": "json"}},
    "root": {"handlers": ["stdout"], "level": os.environ.get("LOG_LEVEL", "INFO")},
}
