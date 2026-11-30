#!/usr/bin/env bash
# Usage: scripts/ci/build-images.sh <tag>
# Lints Dockerfiles, builds both images, and fails on CRITICAL vulnerabilities
# that have a fix available. Images are saved to build/ for scanning.
set -euo pipefail
TAG="${1:?tag required}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HADOLINT_IMAGE="${HADOLINT_IMAGE:-hadolint/hadolint:v2.12.0}"
TRIVY_IMAGE="${TRIVY_IMAGE:-aquasec/trivy:0.58.1}"
export DOCKER_BUILDKIT=1
mkdir -p "$ROOT/build"

for svc in orders-api notify-svc; do
  echo "== ${svc}: hadolint"
  docker run --rm -i "$HADOLINT_IMAGE" hadolint --failure-threshold warning - <"$ROOT/apps/${svc}/Dockerfile"

  echo "== ${svc}: build ${TAG}"
  docker build --pull \
    --label "org.opencontainers.image.revision=${TAG}" \
    -t "${svc}:${TAG}" "$ROOT/apps/${svc}"
  docker image ls "${svc}:${TAG}" --format '   size: {{.Size}}'

  echo "== ${svc}: trivy"
  docker save "${svc}:${TAG}" -o "$ROOT/build/${svc}.tar"
  # Bitbucket only allows bind mounts below the clone dir, hence --input on a tarball.
  docker run --rm -v "$ROOT/build:/work" "$TRIVY_IMAGE" image \
    --input "/work/${svc}.tar" --severity CRITICAL --ignore-unfixed --exit-code 1 --no-progress
done
