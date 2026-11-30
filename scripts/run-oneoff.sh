#!/usr/bin/env bash
# Run a one-off command in an orders-api container, in the same subnets and
# security group as the service, with the same secrets. Prints the logs and
# exits with the container's exit code.
#
# Usage:
#   scripts/run-oneoff.sh <env> [--db-host <host>] -- <command...>
#
# Examples:
#   scripts/run-oneoff.sh production -- python manage.py showmigrations
#   scripts/run-oneoff.sh production --db-host orders-production-pitr.xxxx.eu-west-2.rds.amazonaws.com \
#     -- python manage.py shell -c "from orders.models import Order; print(Order.objects.count())"
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

ENVIRONMENT="${1:-}"; require_env "$ENVIRONMENT"
shift
DB_HOST_OVERRIDE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --db-host) DB_HOST_OVERRIDE="$2"; shift 2 ;;
    --) shift; break ;;
    *) die "unexpected argument $1 (put the command after --)" ;;
  esac
done
[[ $# -gt 0 ]] || die "no command given"

CLUSTER="$(cluster_name "$ENVIRONMENT")"
TASK_DEF="$(service_task_def "$ENVIRONMENT" orders-api)"
NETWORK="$(aws ecs describe-services --cluster "$CLUSTER" --services orders-api \
  --query 'services[0].networkConfiguration' --output json)"

ENV_OVERRIDES='[{"name":"RUN_MIGRATIONS","value":"false"}]'
if [[ -n "$DB_HOST_OVERRIDE" ]]; then
  ENV_OVERRIDES="$(jq -c --arg h "$DB_HOST_OVERRIDE" '. + [{"name":"DB_HOST","value":$h}]' <<<"$ENV_OVERRIDES")"
fi
# NUL-separated via stdin so arguments such as "-c" are never parsed by jq itself.
COMMAND_JSON="$(printf '%s\0' "$@" | jq -Rsc 'split("\u0000")[:-1]')"
OVERRIDES="$(jq -cn --argjson env "$ENV_OVERRIDES" --argjson cmd "$COMMAND_JSON" \
  '{containerOverrides:[{name:"orders-api", command:$cmd, environment:$env}]}')"

log "starting one-off task on ${TASK_DEF##*/}: $*"
TASK_ARN="$(aws ecs run-task --cluster "$CLUSTER" --task-definition "$TASK_DEF" \
  --launch-type FARGATE --network-configuration "$NETWORK" --overrides "$OVERRIDES" \
  --started-by "oneoff-${USER:-ci}" --query 'tasks[0].taskArn' --output text)"
log "task ${TASK_ARN##*/} started; waiting for it to stop"
aws ecs wait tasks-stopped --cluster "$CLUSTER" --tasks "$TASK_ARN"

aws logs tail "/ecs/${CLUSTER}/orders-api" --log-stream-names "ecs/orders-api/${TASK_ARN##*/}" --format short || true
EXIT_CODE="$(aws ecs describe-tasks --cluster "$CLUSTER" --tasks "$TASK_ARN" \
  --query 'tasks[0].containers[0].exitCode' --output text)"
log "exit code: ${EXIT_CODE}"
[[ "$EXIT_CODE" == "0" ]]
