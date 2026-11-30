#!/usr/bin/env bash
# Shared helpers for deploy / verify / rollback scripts. Sourced, not executed.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="${REPO_ROOT}/infra/live"
ENV_DIR="${REPO_ROOT}/infra/environments"
PROJECT="${PROJECT:-orders}"
# shellcheck disable=SC2034 # used by the scripts that source this file
SERVICES=(orders-api notify-svc)
export AWS_REGION="${AWS_REGION:-eu-west-2}"
export TF_IN_AUTOMATION=1

log() { printf '\033[1;34m[%s]\033[0m %s\n' "$(date -u +%H:%M:%S)" "$*" >&2; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

require_env() {
  case "${1:-}" in
    staging | production) ;;
    *) die "environment must be 'staging' or 'production' (got '${1:-}')" ;;
  esac
}

cluster_name() { echo "${PROJECT}-$1"; }
family_name() { echo "${PROJECT}-$1-$2"; } # env, service

# Image tag of a task definition ARN (everything after the last ':' of the image).
image_tag_of_task_def() {
  local image
  image="$(aws ecs describe-task-definition --task-definition "$1" \
    --query 'taskDefinition.containerDefinitions[0].image' --output text)"
  echo "${image##*:}"
}

# Task definition ARN currently set on a service (the PRIMARY deployment).
service_task_def() {
  aws ecs describe-services --cluster "$(cluster_name "$1")" --services "$2" \
    --query 'services[0].taskDefinition' --output text
}

# Image tag currently deployed for an environment (orders-api is the reference;
# both services always ship the same tag). Empty if the service does not exist yet.
current_image_tag() {
  local td
  td="$(service_task_def "$1" orders-api 2>/dev/null || true)"
  if [[ -z "$td" || "$td" == "None" ]]; then
    echo ""
    return 0
  fi
  image_tag_of_task_def "$td"
}

tf_init() {
  log "terraform init (${1})"
  terraform -chdir="$TF_DIR" init -input=false -reconfigure \
    -backend-config="${ENV_DIR}/${1}.backend.hcl" >&2
}
