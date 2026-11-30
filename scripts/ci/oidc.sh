# shellcheck shell=sh
# Source me (POSIX sh, works in Alpine's ash; `.` cannot pass arguments in sh):
#   export AWS_ROLE_ARN=<role-arn> && . scripts/ci/oidc.sh
# Exchanges the Bitbucket step's OIDC token for AWS credentials. The AWS CLI and
# the Terraform AWS provider both read AWS_ROLE_ARN + AWS_WEB_IDENTITY_TOKEN_FILE
# natively, so no access keys are ever stored in Bitbucket.
: "${AWS_ROLE_ARN:?set AWS_ROLE_ARN to the role to assume before sourcing}"
: "${BITBUCKET_STEP_OIDC_TOKEN:?the step must set 'oidc: true'}"
AWS_WEB_IDENTITY_TOKEN_FILE="$(mktemp)"
printf '%s' "$BITBUCKET_STEP_OIDC_TOKEN" >"$AWS_WEB_IDENTITY_TOKEN_FILE"
AWS_ROLE_SESSION_NAME="$(printf 'bitbucket-%s-%s' "${BITBUCKET_BUILD_NUMBER:-local}" "${BITBUCKET_STEP_UUID:-x}" | tr -cd 'A-Za-z0-9+=,.@_-' | cut -c1-64)"
AWS_REGION="${AWS_REGION:-eu-west-2}"
export AWS_WEB_IDENTITY_TOKEN_FILE AWS_ROLE_ARN AWS_ROLE_SESSION_NAME AWS_REGION
aws sts get-caller-identity --query Arn --output text
