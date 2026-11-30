# syntax=docker/dockerfile:1.7
# notify-svc: Node.js, zero runtime dependencies.
#  deps:    installs production dependencies only (none today; the stage keeps
#           the pattern ready for when some are added).
#  runtime: slim Node image as USER node, apt-upgraded so CRITICAL OS CVEs can
#           be patched here (distroless cannot).

# checkov:skip=CKV_DOCKER_7:Base images are pinned via ARG (checkov cannot resolve ARG in FROM)
ARG NODE_IMAGE=node:22-bookworm-slim

############################
# hadolint ignore=DL3006
FROM ${NODE_IMAGE} AS deps
############################
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts --no-audit --no-fund \
 && mkdir -p node_modules

############################
# hadolint ignore=DL3006
FROM ${NODE_IMAGE} AS runtime
############################
LABEL org.opencontainers.image.title="notify-svc" \
      org.opencontainers.image.source="https://github.com/your-org/orders-platform"

ENV NODE_ENV=production \
    PORT=3000

# hadolint ignore=DL3008
RUN apt-get update \
 && apt-get upgrade -y --no-install-recommends \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src

# Official Node image ships a non-root `node` user (uid 1000).
USER node
EXPOSE 3000

HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD ["node", "src/healthcheck.js"]

CMD ["node", "src/server.js"]
