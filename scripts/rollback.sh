#!/usr/bin/env bash
# Roll an environment back to a previous image.
#
# Usage:
#   scripts/rollback.sh <env> [image_tag]          # default: the release before the current one
#   scripts/rollback.sh <env> [image_tag] --fast   # break-glass: skip Terraform
#   scripts/rollback.sh <env> --list               # show release history
#
# Standard path: re-deploy the old tag through Terraform (deploy.sh), exactly
# like a normal release: state stays truthful, verification and smoke tests run.
#
# --fast: point each ECS service straight at the old task-definition revision
# with the AWS CLI. Use only when Terraform cannot run (state lock stuck,
# pipeline outage). The next normal deploy reconciles Terraform state.
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

ENVIRONMENT="${1:-}"; require_env "$ENVIRONMENT"
shift
TARGET_TAG=""
FAST=0
LIST=0
for arg in "$@"; do
  case "$arg" in
    --fast) FAST=1 ;;
    --list) LIST=1 ;;
    -*) die "unknown flag $arg" ;;
    *) TARGET_TAG="$arg" ;;
  esac
done

CLUSTER="$(cluster_name "$ENVIRONMENT")"
REF_FAMILY="$(family_name "$ENVIRONMENT" orders-api)"

# Release history = ACTIVE task-definition revisions, newest first (Terraform
# registers one per deploy and keeps old ones: skip_destroy = true).
revisions() { # family
  aws ecs list-task-definitions --family-prefix "$1" --status ACTIVE --sort DESC \
    --query 'taskDefinitionArns[]' --output text | tr '\t' '\n' | grep -v '^$' || true
}

if [[ $LIST -eq 1 ]]; then
  log "release history for ${REF_FAMILY} (newest first):"
  while read -r arn; do
    printf '  %-40s %s\n' "${arn##*/}" "$(image_tag_of_task_def "$arn")"
  done < <(revisions "$REF_FAMILY")
  exit 0
fi

CURRENT_TAG="$(current_image_tag "$ENVIRONMENT")"
[[ -n "$CURRENT_TAG" ]] || die "nothing is deployed to ${ENVIRONMENT}"
log "currently deployed: ${CURRENT_TAG}"

if [[ -z "$TARGET_TAG" ]]; then
  while read -r arn; do
    tag="$(image_tag_of_task_def "$arn")"
    if [[ "$tag" != "$CURRENT_TAG" ]]; then
      TARGET_TAG="$tag"
      break
    fi
  done < <(revisions "$REF_FAMILY")
  [[ -n "$TARGET_TAG" ]] || die "no earlier release found in task-definition history"
  log "previous release: ${TARGET_TAG}"
fi

[[ "$TARGET_TAG" != "$CURRENT_TAG" ]] || die "${TARGET_TAG} is already deployed"

# The image must still exist in ECR for every service (lifecycle keeps the last 50).
registry_args=()
[[ -n "${ECR_REGISTRY_ID:-}" ]] && registry_args=(--registry-id "$ECR_REGISTRY_ID")
for svc in "${SERVICES[@]}"; do
  aws ecr describe-images "${registry_args[@]}" --repository-name "$svc" \
    --image-ids "imageTag=${TARGET_TAG}" --query 'imageDetails[0].imageTags' --output text >/dev/null \
    || die "image ${svc}:${TARGET_TAG} not found in ECR"
done
log "images present in ECR for ${TARGET_TAG}"

if [[ $FAST -eq 0 ]]; then
  log "rolling ${ENVIRONMENT} back ${CURRENT_TAG} -> ${TARGET_TAG} via Terraform"
  exec "$(dirname "$0")/deploy.sh" "$ENVIRONMENT" "$TARGET_TAG"
fi

log "BREAK-GLASS: rolling ${ENVIRONMENT} back ${CURRENT_TAG} -> ${TARGET_TAG} directly in ECS"
for svc in "${SERVICES[@]}"; do
  target_arn=""
  while read -r arn; do
    if [[ "$(image_tag_of_task_def "$arn")" == "$TARGET_TAG" ]]; then
      target_arn="$arn"
      break
    fi
  done < <(revisions "$(family_name "$ENVIRONMENT" "$svc")")
  [[ -n "$target_arn" ]] || die "no task definition revision of ${svc} uses ${TARGET_TAG}"
  log "${svc}: update-service -> ${target_arn##*/}"
  aws ecs update-service --cluster "$CLUSTER" --service "$svc" \
    --task-definition "$target_arn" --query 'service.taskDefinition' --output text >/dev/null
done

log "waiting for services to become stable"
aws ecs wait services-stable --cluster "$CLUSTER" --services "${SERVICES[@]}"
log "rolled back to ${TARGET_TAG}. Terraform state still references ${CURRENT_TAG}:"
log "the next pipeline deploy (or 'scripts/rollback.sh ${ENVIRONMENT} ${TARGET_TAG}') reconciles it."
