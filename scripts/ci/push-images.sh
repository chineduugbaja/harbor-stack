#!/usr/bin/env bash
# Usage: scripts/ci/push-images.sh <tag> <registry>   e.g. 111111111111.dkr.ecr.eu-west-2.amazonaws.com
# Pushes the images built by build-images.sh. Tags are immutable in ECR, so a
# re-run of the same commit is a no-op rather than an overwrite.
set -euo pipefail
TAG="${1:?tag required}"
REGISTRY="${2:?registry required}"

aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY"
for svc in orders-api notify-svc; do
  if aws ecr describe-images --repository-name "$svc" --image-ids "imageTag=${TAG}" >/dev/null 2>&1; then
    echo "== ${svc}:${TAG} already in ECR (immutable); skipping"
    continue
  fi
  docker tag "${svc}:${TAG}" "${REGISTRY}/${svc}:${TAG}"
  docker push "${REGISTRY}/${svc}:${TAG}"
done
