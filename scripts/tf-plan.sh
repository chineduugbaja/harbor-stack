#!/usr/bin/env bash
# Usage: scripts/tf-plan.sh <env> [image_tag] [plan_file]
# Plans infra/live for an environment. When image_tag is omitted the tag that is
# currently running is used, so a PR plan shows only infrastructure changes.
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

ENVIRONMENT="${1:-}"; require_env "$ENVIRONMENT"
PLAN_FILE="${3:-${REPO_ROOT}/tfplan-${ENVIRONMENT}}"

tf_init "$ENVIRONMENT"

IMAGE_TAG="${2:-}"
if [[ -z "$IMAGE_TAG" ]]; then
  IMAGE_TAG="$(current_image_tag "$ENVIRONMENT")"
  IMAGE_TAG="${IMAGE_TAG:-not-yet-deployed}"
  log "no image tag given; using currently deployed tag: ${IMAGE_TAG}"
fi

log "terraform plan ${ENVIRONMENT} (image_tag=${IMAGE_TAG})"
terraform -chdir="$TF_DIR" plan -input=false -lock-timeout=5m \
  -var-file="${ENV_DIR}/${ENVIRONMENT}.tfvars" \
  -var="image_tag=${IMAGE_TAG}" \
  -out="$PLAN_FILE"

terraform -chdir="$TF_DIR" show -no-color "$PLAN_FILE" > "${PLAN_FILE}.txt"
log "plan written to ${PLAN_FILE} (human-readable: ${PLAN_FILE}.txt)"
