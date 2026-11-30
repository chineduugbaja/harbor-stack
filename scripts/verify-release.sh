#!/usr/bin/env bash
# Usage: scripts/verify-release.sh <env>
# Confirms each ECS service is running exactly the task definition Terraform
# just registered. If ECS auto-rolled back (circuit breaker or 5xx alarm) the
# service is "stable" but on the OLD revision; this turns that into a failure.
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

ENVIRONMENT="${1:-}"; require_env "$ENVIRONMENT"
CLUSTER="$(cluster_name "$ENVIRONMENT")"
EXPECTED_JSON="$(terraform -chdir="$TF_DIR" output -json services)"

failed=0
for svc in "${SERVICES[@]}"; do
  expected="$(jq -r --arg s "$svc" '.[$s].task_definition_arn' <<<"$EXPECTED_JSON")"
  # shellcheck disable=SC2016 # backticks are JMESPath literals, not shell
  read -r actual rollout running desired < <(
    aws ecs describe-services --cluster "$CLUSTER" --services "$svc" \
      --query 'services[0].[taskDefinition, deployments[?status==`PRIMARY`]|[0].rolloutState, runningCount, desiredCount]' \
      --output text
  )
  if [[ "$actual" != "$expected" ]]; then
    log "✗ ${svc}: running ${actual##*/}, expected ${expected##*/} - ECS rolled the deployment back"
    failed=1
  elif [[ "$rollout" != "COMPLETED" || "$running" != "$desired" ]]; then
    log "✗ ${svc}: rollout=${rollout} running=${running}/${desired}"
    failed=1
  else
    log "✓ ${svc}: ${actual##*/} rollout COMPLETED, ${running}/${desired} tasks"
  fi
done

[[ $failed -eq 0 ]] || die "release verification failed for ${ENVIRONMENT}; see 'aws ecs describe-services' events and RUNBOOK.md"
