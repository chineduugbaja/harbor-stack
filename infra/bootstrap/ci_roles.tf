# CI → AWS via OIDC (GitHub Actions and/or Bitbucket). No long-lived keys.
# Deploy roles are scoped to GitHub Environments / Bitbucket deployment envs.

data "aws_partition" "current" {}

locals {
  partition   = data.aws_partition.current.partition
  account     = var.aws_account_id
  state_arn   = aws_s3_bucket.tfstate.arn
  ci_max_hour = 3600

  use_github    = var.github_repository != null
  use_bitbucket = var.bitbucket_workspace != null

  github_oidc_host    = "token.actions.githubusercontent.com"
  bitbucket_oidc_host = local.use_bitbucket ? "api.bitbucket.org/2.0/workspaces/${var.bitbucket_workspace}/pipelines-config/identity/oidc" : null
  bitbucket_oidc_aud  = local.use_bitbucket ? "ari:cloud:bitbucket::workspace/${var.bitbucket_workspace_uuid}" : null
}

check "ci_oidc_configured" {
  assert {
    condition     = local.use_github || local.use_bitbucket
    error_message = "Set github_repository and/or the bitbucket_* variables so CI can assume roles via OIDC."
  }
}

check "bitbucket_complete" {
  assert {
    condition = !local.use_bitbucket || (
      var.bitbucket_workspace_uuid != null &&
      var.bitbucket_repository_uuid != null &&
      alltrue([for e in values(var.environments) : try(e.deployment_environment_uuid, null) != null])
    )
    error_message = "Bitbucket OIDC needs bitbucket_workspace_uuid, bitbucket_repository_uuid, and deployment_environment_uuid on every environment."
  }
}

resource "aws_iam_openid_connect_provider" "github" {
  count = local.use_github ? 1 : 0

  url            = "https://${local.github_oidc_host}"
  client_id_list = ["sts.amazonaws.com"]
  # Required by the API; AWS manages the trust store for this issuer.
  thumbprint_list = [
    "6938fd4d98bab03faadb97b34396831e3780aea1",
    "1c58a3a8518e8759bf075b76b750d4f2df264fcd",
  ]
}

resource "aws_iam_openid_connect_provider" "bitbucket" {
  count = local.use_bitbucket ? 1 : 0

  url            = "https://${local.bitbucket_oidc_host}"
  client_id_list = [local.bitbucket_oidc_aud]
}

data "aws_iam_policy_document" "trust_repo" {
  dynamic "statement" {
    for_each = local.use_github ? [1] : []
    content {
      actions = ["sts:AssumeRoleWithWebIdentity"]
      principals {
        type        = "Federated"
        identifiers = [aws_iam_openid_connect_provider.github[0].arn]
      }
      condition {
        test     = "StringEquals"
        variable = "${local.github_oidc_host}:aud"
        values   = ["sts.amazonaws.com"]
      }
      condition {
        test     = "StringLike"
        variable = "${local.github_oidc_host}:sub"
        values   = ["repo:${var.github_repository}:*"]
      }
    }
  }

  dynamic "statement" {
    for_each = local.use_bitbucket ? [1] : []
    content {
      actions = ["sts:AssumeRoleWithWebIdentity"]
      principals {
        type        = "Federated"
        identifiers = [aws_iam_openid_connect_provider.bitbucket[0].arn]
      }
      condition {
        test     = "StringEquals"
        variable = "${local.bitbucket_oidc_host}:aud"
        values   = [local.bitbucket_oidc_aud]
      }
      condition {
        test     = "StringLike"
        variable = "${local.bitbucket_oidc_host}:sub"
        values   = ["${var.bitbucket_repository_uuid}:*"]
      }
    }
  }
}

data "aws_iam_policy_document" "trust_env" {
  for_each = var.environments

  dynamic "statement" {
    for_each = local.use_github ? [1] : []
    content {
      actions = ["sts:AssumeRoleWithWebIdentity"]
      principals {
        type        = "Federated"
        identifiers = [aws_iam_openid_connect_provider.github[0].arn]
      }
      condition {
        test     = "StringEquals"
        variable = "${local.github_oidc_host}:aud"
        values   = ["sts.amazonaws.com"]
      }
      condition {
        test     = "StringEquals"
        variable = "${local.github_oidc_host}:sub"
        values   = ["repo:${var.github_repository}:environment:${each.key}"]
      }
    }
  }

  dynamic "statement" {
    for_each = local.use_bitbucket && try(each.value.deployment_environment_uuid, null) != null ? [1] : []
    content {
      actions = ["sts:AssumeRoleWithWebIdentity"]
      principals {
        type        = "Federated"
        identifiers = [aws_iam_openid_connect_provider.bitbucket[0].arn]
      }
      condition {
        test     = "StringEquals"
        variable = "${local.bitbucket_oidc_host}:aud"
        values   = [local.bitbucket_oidc_aud]
      }
      condition {
        test     = "StringLike"
        variable = "${local.bitbucket_oidc_host}:sub"
        values   = ["${var.bitbucket_repository_uuid}:${each.value.deployment_environment_uuid}:*"]
      }
    }
  }
}

resource "aws_iam_role" "plan" {
  name                 = "${var.project}-ci-plan"
  description          = "CI: terraform plan (read-only)"
  assume_role_policy   = data.aws_iam_policy_document.trust_repo.json
  max_session_duration = local.ci_max_hour
}

resource "aws_iam_role_policy_attachment" "plan_readonly" {
  role       = aws_iam_role.plan.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "plan_extra" {
  statement {
    sid       = "StateLockFile"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.state_arn}/live/*.tflock"]
  }
  statement {
    sid    = "NoSecretValues"
    effect = "Deny"

    # Keep kms:Decrypt — needed to read SSE-KMS state objects.
    actions = [
      "secretsmanager:GetSecretValue",
      "ssm:GetParameter*",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "plan_extra" {
  name   = "state-lock-and-deny-secrets"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.plan_extra.json
}

resource "aws_iam_role" "publish" {
  count                = var.create_ecr_repositories ? 1 : 0
  name                 = "${var.project}-ci-publish"
  description          = "CI: push images to ECR"
  assume_role_policy   = data.aws_iam_policy_document.trust_repo.json
  max_session_duration = local.ci_max_hour
}

data "aws_iam_policy_document" "publish" {
  count = var.create_ecr_repositories ? 1 : 0
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
      "ecr:BatchGetImage",
      "ecr:DescribeImages",
      "ecr:DescribeImageScanFindings",
    ]
    resources = [for r in aws_ecr_repository.this : r.arn]
  }
}

resource "aws_iam_role_policy" "publish" {
  count  = var.create_ecr_repositories ? 1 : 0
  name   = "push-images"
  role   = aws_iam_role.publish[0].id
  policy = data.aws_iam_policy_document.publish[0].json
}

resource "aws_iam_role" "deploy" {
  for_each             = var.environments
  name                 = "${var.project}-deploy-${each.key}"
  description          = "CI: terraform apply for ${each.key} (deployment environment only)"
  assume_role_policy   = data.aws_iam_policy_document.trust_env[each.key].json
  max_session_duration = local.ci_max_hour
}

data "aws_iam_policy_document" "deploy" {
  #checkov:skip=CKV_AWS_356:Terraform deployer must create resources whose ARNs do not exist yet; region-locked and name/tag-scoped where it matters
  for_each = var.environments

  statement {
    sid       = "StateBucket"
    actions   = ["s3:ListBucket"]
    resources = [local.state_arn]
  }
  statement {
    sid       = "OwnStateOnly"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.state_arn}/live/${each.key}.tfstate", "${local.state_arn}/live/${each.key}.tfstate.tflock"]
  }

  statement {
    sid = "ManageStackServices"
    actions = [
      "ec2:*",
      "ecs:*",
      "elasticloadbalancing:*",
      "rds:*",
      "logs:*",
      "cloudwatch:*",
      "sns:*",
      "acm:*",
      "application-autoscaling:*",
      "ecr:Describe*",
      "ecr:Get*",
      "ecr:List*",
      "kms:CreateKey",
      "kms:ListAliases",
      "kms:ListKeys",
      "kms:DescribeKey",
      "secretsmanager:ListSecrets",
      "secretsmanager:GetRandomPassword",
      "sts:GetCallerIdentity",
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.aws_region]
    }
  }

  statement {
    sid       = "OwnKmsKeysByTag"
    actions   = ["kms:*"]
    resources = ["arn:${local.partition}:kms:${var.aws_region}:${local.account}:key/*"]
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Environment"
      values   = [each.key]
    }
  }

  statement {
    sid       = "OwnKmsAlias"
    actions   = ["kms:CreateAlias", "kms:DeleteAlias", "kms:UpdateAlias"]
    resources = ["arn:${local.partition}:kms:${var.aws_region}:${local.account}:alias/${var.project}-${each.key}"]
  }

  statement {
    sid       = "OwnSecretsOnly"
    actions   = ["secretsmanager:*"]
    resources = ["arn:${local.partition}:secretsmanager:${var.aws_region}:${local.account}:secret:${var.project}-${each.key}/*"]
  }

  statement {
    sid = "OwnRolesOnly"
    actions = [
      "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:UpdateRole",
      "iam:UpdateAssumeRolePolicy", "iam:TagRole", "iam:UntagRole",
      "iam:PutRolePolicy", "iam:GetRolePolicy", "iam:DeleteRolePolicy",
      "iam:ListRolePolicies", "iam:ListAttachedRolePolicies", "iam:ListInstanceProfilesForRole",
    ]
    resources = ["arn:${local.partition}:iam::${local.account}:role/${var.project}-${each.key}-*"]
  }

  statement {
    sid       = "PassOwnRolesToEcsAndFlowLogs"
    actions   = ["iam:PassRole"]
    resources = ["arn:${local.partition}:iam::${local.account}:role/${var.project}-${each.key}-*"]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com", "vpc-flow-logs.amazonaws.com"]
    }
  }

  statement {
    sid       = "ServiceLinkedRoles"
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "iam:AWSServiceName"
      values = [
        "ecs.amazonaws.com",
        "ecs.application-autoscaling.amazonaws.com",
        "elasticloadbalancing.amazonaws.com",
        "rds.amazonaws.com",
      ]
    }
  }

  statement {
    sid       = "OwnDnsZone"
    actions   = ["route53:ChangeResourceRecordSets", "route53:GetHostedZone", "route53:ListResourceRecordSets", "route53:ListTagsForResource"]
    resources = ["arn:${local.partition}:route53:::hostedzone/${each.value.route53_zone_id}"]
  }

  statement {
    sid       = "DnsChangeStatus"
    actions   = ["route53:GetChange", "route53:ListHostedZones"]
    resources = ["*"]
  }

  statement {
    sid       = "AlbLogBucket"
    actions   = ["s3:*"]
    resources = ["arn:${local.partition}:s3:::${var.project}-${each.key}-alb-logs-*"]
  }

  statement {
    sid    = "NeverTouchIdentityOrCiRoles"
    effect = "Deny"
    actions = [
      "iam:CreateUser", "iam:CreateAccessKey", "iam:CreateLoginProfile",
      "iam:AttachRolePolicy", "iam:CreatePolicy", "iam:CreatePolicyVersion",
      "organizations:*", "account:*",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "deploy" {
  for_each = var.environments
  name     = "terraform-apply-${each.key}"
  role     = aws_iam_role.deploy[each.key].id
  policy   = data.aws_iam_policy_document.deploy[each.key].json
}
