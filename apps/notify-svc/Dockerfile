# syntax=docker/dockerfile:1.7
# notify-svc: Node.js, zero runtime dependencies.
#  deps:    installs production dependencies only (none today; the stage keeps
#           the pattern ready for when some are added).
#  runtime: distroless Node.js, runs as the built-in non-root user (uid 65532).
#           No shell, no package manager -> minimal attack surface.

# checkov:skip=CKV_DOCKER_7:Base images are pinned via ARG (checkov cannot resolve ARG in FROM)
ARG NODE_BUILD_IMAGE=node:22-bookworm-slim
ARG NODE_RUNTIME_IMAGE=gcr.io/distroless/nodejs22-debian12:nonroot

############################
# hadolint ignore=DL3006
FROM ${NODE_BUILD_IMAGE} AS deps
############################
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts --no-audit --no-fund \
 && mkdir -p node_modules

############################
# hadolint ignore=DL3006
FROM ${NODE_RUNTIME_IMAGE} AS runtime
############################
LABEL org.opencontainers.image.title="notify-svc" \
      org.opencontainers.image.source="https://github.com/your-org/orders-platform"

ENV NODE_ENV=production \
    PORT=3000

WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src

USER nonroot
EXPOSE 3000

HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD ["/nodejs/bin/node", "src/healthcheck.js"]

# distroless/nodejs's ENTRYPOINT is the node binary.
CMD ["src/server.js"]
