#!/usr/bin/env bash
# Usage:
#   scripts/deploy.sh <env> <image_tag>           plan + apply + verify + smoke test
#   scripts/deploy.sh <env> --plan-file <file>    apply a plan that was reviewed earlier
#
# Every deploy (and every rollback) goes through Terraform, so state always
# describes what is running and there is no drift to reconcile afterwards.
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

ENVIRONMENT="${1:-}"; require_env "$ENVIRONMENT"
shift

if [[ "${1:-}" == "--plan-file" ]]; then
  PLAN_FILE="${2:?plan file required}"
  [[ -f "$PLAN_FILE" ]] || die "plan file not found: $PLAN_FILE"
  tf_init "$ENVIRONMENT"
else
  IMAGE_TAG="${1:?usage: deploy.sh <env> <image_tag>}"
  PLAN_FILE="${REPO_ROOT}/tfplan-${ENVIRONMENT}"
  "$(dirname "$0")/tf-plan.sh" "$ENVIRONMENT" "$IMAGE_TAG" "$PLAN_FILE"
fi

log "terraform apply ${ENVIRONMENT}"
# wait_for_steady_state on the ECS services makes this block until the rollout
# settles (or fails), typically 2-5 minutes.
terraform -chdir="$TF_DIR" apply -input=false -lock-timeout=5m "$PLAN_FILE"

"$(dirname "$0")/verify-release.sh" "$ENVIRONMENT"
"$(dirname "$0")/smoke-test.sh" "$(terraform -chdir="$TF_DIR" output -raw url)"
log "deploy of $(terraform -chdir="$TF_DIR" output -raw image_tag) to ${ENVIRONMENT} complete"
