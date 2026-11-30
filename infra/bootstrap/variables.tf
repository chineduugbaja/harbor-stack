variable "project" {
  type    = string
  default = "orders"
}

variable "aws_region" {
  type    = string
  default = "eu-west-2"
}

variable "aws_account_id" {
  type = string
}

variable "environments" {
  description = <<-EOT
    Environments in this account, keyed by name.
    route53_zone_id is required. deployment_environment_uuid is Bitbucket-only
    (include braces); GitHub trust uses environment:<name> instead.
  EOT
  type = map(object({
    route53_zone_id             = string
    deployment_environment_uuid = optional(string)
  }))
}

variable "github_repository" {
  description = "OWNER/NAME for GitHub Actions OIDC. Null disables GitHub."
  type        = string
  default     = null
}

variable "bitbucket_workspace" {
  description = "Workspace slug for Bitbucket OIDC. Null disables Bitbucket."
  type        = string
  default     = null
}

variable "bitbucket_workspace_uuid" {
  description = "Workspace UUID without braces (OIDC audience)."
  type        = string
  default     = null
}

variable "bitbucket_repository_uuid" {
  description = "Repository UUID including braces, e.g. {1de489be-...}."
  type        = string
  default     = null
}

variable "create_ecr_repositories" {
  description = "Create ECR repos here (exactly one account should set this true)."
  type        = bool
  default     = true
}

variable "ecr_pull_account_ids" {
  description = "Other accounts allowed to pull images (e.g. production)."
  type        = list(string)
  default     = []
}

variable "ecr_keep_images" {
  description = "Tagged images retained per repo (limits how far rollback can go)."
  type        = number
  default     = 50
}
