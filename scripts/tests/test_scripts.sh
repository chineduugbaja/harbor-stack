#!/usr/bin/env bash
# Exercises deploy / verify / rollback logic against fake `aws`, `terraform`
# and `curl` binaries that simulate an ECS release history. No AWS access needed.
#
#   bash scripts/tests/test_scripts.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PASS=0
FAIL=0

setup() {
  WORK="$(mktemp -d)"
  export FAKE_STATE="$WORK/state"
  mkdir -p "$WORK/bin" "$FAKE_STATE"
  : >"$FAKE_STATE/calls.log"

  # Release history, newest first. orders-api rev 5 and 4 share a tag (rev 4
  # was an env-var-only change), which "previous release" must skip over.
  cat >"$FAKE_STATE/taskdefs" <<'EOF'
orders-staging-orders-api:5 ccc
orders-staging-orders-api:4 ccc
orders-staging-orders-api:3 bbb
orders-staging-orders-api:2 aaa
orders-staging-notify-svc:7 ccc
orders-staging-notify-svc:6 bbb
orders-staging-notify-svc:5 aaa
EOF
  printf 'orders-api orders-staging-orders-api:5\nnotify-svc orders-staging-notify-svc:7\n' >"$FAKE_STATE/services"
  printf 'aaa\nbbb\nccc\nddd\n' >"$FAKE_STATE/ecr_tags"
  # What Terraform "just registered" (verify-release compares against this).
  echo "orders-staging-orders-api:5 orders-staging-notify-svc:7" >"$FAKE_STATE/tf_expected"

  cat >"$WORK/bin/aws" <<'EOF'
#!/usr/bin/env bash
echo "aws $*" >>"$FAKE_STATE/calls.log"
arg() { local k="$1"; shift; while [[ $# -gt 0 ]]; do [[ "$1" == "$k" ]] && { echo "$2"; return; }; shift; done; }
arn() { echo "arn:aws:ecs:eu-west-2:111111111111:task-definition/$1"; }
case "$1 $2" in
  "ecs describe-services")
    svc="$(arg --services "$@")"
    td="$(awk -v s="$svc" '$1==s{print $2}' "$FAKE_STATE/services")"
    if [[ "$*" == *rolloutState* ]]; then
      printf '%s\tCOMPLETED\t2\t2\n' "$(arn "$td")"
    else
      arn "$td"
    fi ;;
  "ecs describe-task-definition")
    td="$(arg --task-definition "$@")"; td="${td##*/}"
    tag="$(awk -v t="$td" '$1==t{print $2}' "$FAKE_STATE/taskdefs")"
    echo "111111111111.dkr.ecr.eu-west-2.amazonaws.com/${td%:*}:${tag}" ;;
  "ecs list-task-definitions")
    fam="$(arg --family-prefix "$@")"
    awk -v f="$fam" 'index($1, f":")==1{print $1}' "$FAKE_STATE/taskdefs" | while read -r t; do printf '%s\t' "$(arn "$t")"; done; echo ;;
  "ecr describe-images")
    tag="$(arg --image-ids "$@")"; tag="${tag#imageTag=}"
    grep -qx "$tag" "$FAKE_STATE/ecr_tags" && echo "$tag" || { echo "ImageNotFoundException" >&2; exit 254; } ;;
  "ecs update-service")
    svc="$(arg --service "$@")"; td="$(arg --task-definition "$@")"
    awk -v s="$svc" -v t="${td##*/}" '$1==s{$2=t}1' "$FAKE_STATE/services" >"$FAKE_STATE/s.tmp" && mv "$FAKE_STATE/s.tmp" "$FAKE_STATE/services"
    echo "$td" ;;
  "ecs wait") exit 0 ;;
  *) echo "fake aws: unhandled: $*" >&2; exit 99 ;;
esac
EOF

  cat >"$WORK/bin/terraform" <<'EOF'
#!/usr/bin/env bash
echo "terraform $*" >>"$FAKE_STATE/calls.log"
args="$*"
case "$args" in
  *" output -json services"*)
    read -r o n <"$FAKE_STATE/tf_expected"
    printf '{"orders-api":{"task_definition_arn":"arn:aws:ecs:eu-west-2:111111111111:task-definition/%s"},"notify-svc":{"task_definition_arn":"arn:aws:ecs:eu-west-2:111111111111:task-definition/%s"}}\n' "$o" "$n" ;;
  *" output -raw url"*) echo "https://api.staging.example.com" ;;
  *" output -raw image_tag"*) cat "$FAKE_STATE/last_tag" 2>/dev/null ;;
  *" plan "*)
    tag="$(sed -n 's/.*-var=image_tag=\([^ ]*\).*/\1/p' <<<"$args")"
    echo "$tag" >"$FAKE_STATE/last_tag" ;;
  *) exit 0 ;;
esac
EOF

  cat >"$WORK/bin/curl" <<'EOF'
#!/usr/bin/env bash
url="${!#}"
case "$url" in
  */orders | */orders/health/db | */notify/health) echo -n 200 ;;
  */notify) echo -n 202 ;;
  *) echo -n 404 ;;
esac
EOF
  chmod +x "$WORK/bin/"*
  export PATH="$WORK/bin:$PATH"
  export SMOKE_SLEEP=0 SMOKE_ATTEMPTS=2
}

teardown() { rm -rf "$WORK" "$ROOT"/tfplan-staging "$ROOT"/tfplan-staging.txt; }

run_test() { # name, function
  setup
  if out="$("$2" 2>&1)"; then
    echo "ok   - $1"
    PASS=$((PASS + 1))
  else
    echo "FAIL - $1"
    printf '       %s\n' "$out"
    FAIL=$((FAIL + 1))
  fi
  teardown
}

planned_tag() { grep -o 'image_tag=[^ ]*' "$FAKE_STATE/calls.log" | tail -1 | cut -d= -f2; }

# ------------------------------------------------------------------ tests
t_rollback_default_picks_previous_distinct_tag() {
  "$ROOT/scripts/rollback.sh" staging >/dev/null 2>&1 || return 1
  [[ "$(planned_tag)" == "bbb" ]] || { echo "planned $(planned_tag), want bbb"; return 1; }
  grep -q "terraform -chdir=.* apply" "$FAKE_STATE/calls.log"
}

t_rollback_to_explicit_tag() {
  "$ROOT/scripts/rollback.sh" staging aaa >/dev/null 2>&1 || return 1
  [[ "$(planned_tag)" == "aaa" ]]
}

t_rollback_refuses_missing_image() {
  if "$ROOT/scripts/rollback.sh" staging zzz 2>"$FAKE_STATE/err"; then return 1; fi
  grep -q "not found in ECR" "$FAKE_STATE/err" && ! grep -q " apply" "$FAKE_STATE/calls.log"
}

t_rollback_refuses_current_tag() {
  if "$ROOT/scripts/rollback.sh" staging ccc 2>"$FAKE_STATE/err"; then return 1; fi
  grep -q "already deployed" "$FAKE_STATE/err"
}

t_fast_rollback_updates_each_service_to_matching_revision() {
  "$ROOT/scripts/rollback.sh" staging --fast >/dev/null 2>&1 || return 1
  grep -q "update-service --cluster orders-staging --service orders-api --task-definition .*orders-staging-orders-api:3" "$FAKE_STATE/calls.log" &&
    grep -q "update-service --cluster orders-staging --service notify-svc --task-definition .*orders-staging-notify-svc:6" "$FAKE_STATE/calls.log" &&
    ! grep -q "^terraform" "$FAKE_STATE/calls.log"
}

t_list_shows_history() {
  out="$("$ROOT/scripts/rollback.sh" staging --list 2>&1)" || return 1
  grep -q "orders-staging-orders-api:3 *bbb" <<<"$out"
}

t_verify_detects_automatic_ecs_rollback() {
  # Terraform registered :6 but ECS rolled the service back to :5.
  echo "orders-staging-orders-api:6 orders-staging-notify-svc:7" >"$FAKE_STATE/tf_expected"
  if "$ROOT/scripts/verify-release.sh" staging 2>"$FAKE_STATE/err"; then return 1; fi
  grep -q "ECS rolled the deployment back" "$FAKE_STATE/err"
}

t_deploy_end_to_end() {
  "$ROOT/scripts/deploy.sh" staging ddd >/dev/null 2>&1 || return 1
  [[ "$(planned_tag)" == "ddd" ]] && grep -q " apply " "$FAKE_STATE/calls.log"
}

t_bad_environment_rejected() {
  ! "$ROOT/scripts/rollback.sh" prod >/dev/null 2>&1
}

run_test "rollback with no tag picks the previous distinct release" t_rollback_default_picks_previous_distinct_tag
run_test "rollback to an explicit tag" t_rollback_to_explicit_tag
run_test "rollback refuses a tag missing from ECR" t_rollback_refuses_missing_image
run_test "rollback refuses the tag already running" t_rollback_refuses_current_tag
run_test "--fast rollback points each service at its own matching revision" t_fast_rollback_updates_each_service_to_matching_revision
run_test "--list prints release history" t_list_shows_history
run_test "verify-release catches an automatic ECS rollback" t_verify_detects_automatic_ecs_rollback
run_test "deploy plans, applies, verifies and smoke-tests" t_deploy_end_to_end
run_test "unknown environment is rejected" t_bad_environment_rejected

echo "${PASS} passed, ${FAIL} failed"
[[ $FAIL -eq 0 ]]
