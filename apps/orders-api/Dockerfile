# syntax=docker/dockerfile:1.7
# orders-api: Django + gunicorn.
#  builder: compiler + MySQL headers, builds mysqlclient into a venv.
#  runtime: slim base + only the MySQL client shared library, non-root, read-only friendly.

# checkov:skip=CKV_DOCKER_7:Base images are pinned via ARG (checkov cannot resolve ARG in FROM)
ARG PYTHON_IMAGE=python:3.12-slim-bookworm

############################
# hadolint ignore=DL3006
FROM ${PYTHON_IMAGE} AS builder
############################
ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PYTHONDONTWRITEBYTECODE=1

# hadolint ignore=DL3008
RUN apt-get update \
 && apt-get install -y --no-install-recommends build-essential default-libmysqlclient-dev pkg-config \
 && rm -rf /var/lib/apt/lists/*

RUN python -m venv /opt/venv
ENV PATH=/opt/venv/bin:$PATH

COPY requirements.txt /tmp/requirements.txt
RUN pip install -r /tmp/requirements.txt

# Amazon RDS CA bundle so the app can verify the DB server certificate (VERIFY_IDENTITY).
RUN python -c "import urllib.request; urllib.request.urlretrieve('https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem', '/opt/rds-global-bundle.pem')"

############################
# hadolint ignore=DL3006
FROM ${PYTHON_IMAGE} AS runtime
############################
LABEL org.opencontainers.image.title="orders-api" \
      org.opencontainers.image.source="https://github.com/your-org/orders-platform"

ENV PATH=/opt/venv/bin:$PATH \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    DJANGO_SETTINGS_MODULE=orders_api.settings \
    PORT=8000

# Runtime needs only the MariaDB/MySQL client library; no compiler, no headers.
# hadolint ignore=DL3008
RUN apt-get update \
 && apt-get install -y --no-install-recommends libmariadb3 \
 && rm -rf /var/lib/apt/lists/* \
 && groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app

COPY --from=builder /opt/venv /opt/venv
COPY --from=builder /opt/rds-global-bundle.pem /etc/ssl/certs/rds-global-bundle.pem

WORKDIR /app
# Code is owned by root and not writable by the app user.
COPY manage.py docker-entrypoint.sh ./
COPY orders_api ./orders_api
COPY orders ./orders

USER 10001:10001
EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=3 \
  CMD ["python", "-c", "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2).status == 200 else 1)"]

ENTRYPOINT ["./docker-entrypoint.sh"]
