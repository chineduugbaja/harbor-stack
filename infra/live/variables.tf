# ---------------------------------------------------------------- identity
variable "project" {
  description = "Short project name; prefixes every resource name."
  type        = string
  default     = "orders"
}

variable "environment" {
  type = string
  validation {
    condition     = contains(["staging", "production"], var.environment)
    error_message = "environment must be staging or production."
  }
}

variable "aws_region" {
  type    = string
  default = "eu-west-2"
}

variable "aws_account_id" {
  description = "Account this environment lives in (enforced via allowed_account_ids)."
  type        = string
}

# ---------------------------------------------------------------- release
variable "image_tag" {
  description = "Immutable image tag (git commit SHA) deployed for both services. Set by the pipeline."
  type        = string
  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$", var.image_tag))
    error_message = "image_tag must be a valid Docker tag."
  }
}

variable "ecr_registry_id" {
  description = "Account that owns the ECR repositories (null = this account). Production pulls the exact images staging tested."
  type        = string
  default     = null
}

variable "ecr_repositories" {
  description = "ECR repository names per service (created by infra/bootstrap)."
  type        = map(string)
  default = {
    orders-api = "orders-api"
    notify-svc = "notify-svc"
  }
}

# ---------------------------------------------------------------- network
variable "vpc_cidr" {
  type = string
}

variable "nat_gateway_count" {
  description = "0 keeps private subnets fully offline (AWS APIs via VPC endpoints)."
  type        = number
  default     = 0
}

variable "interface_endpoint_az_count" {
  type    = number
  default = 2
}

# ---------------------------------------------------------------- edge
variable "domain_name" {
  type = string
}

variable "route53_zone_id" {
  type = string
}

variable "alb_access_logs_enabled" {
  type    = bool
  default = false
}

# ---------------------------------------------------------------- compute
variable "services" {
  description = "Per-service Fargate sizing and scaling bounds."
  type = map(object({
    cpu       = number
    memory    = number
    min_count = number
    max_count = number
  }))
  validation {
    condition     = alltrue([for k in ["orders-api", "notify-svc"] : contains(keys(var.services), k)])
    error_message = "services must define orders-api and notify-svc."
  }
}

variable "enable_execute_command" {
  type    = bool
  default = false
  validation {
    condition     = !(var.environment == "production" && var.enable_execute_command)
    error_message = "ECS Exec (interactive shells) is not allowed in production."
  }
}

# ---------------------------------------------------------------- database
variable "db_instance_class" {
  type = string
}

variable "db_multi_az" {
  type = bool
  validation {
    condition     = var.environment != "production" || var.db_multi_az
    error_message = "Production RDS must be Multi-AZ."
  }
}

variable "db_backup_retention_days" {
  description = "PITR window. See README 'Backups' for the reasoning behind each environment's value."
  type        = number
  validation {
    condition     = var.environment != "production" || var.db_backup_retention_days >= 14
    error_message = "Production needs at least 14 days of point-in-time recovery."
  }
}

variable "db_deletion_protection" {
  type = bool
  validation {
    condition     = var.environment != "production" || var.db_deletion_protection
    error_message = "Production RDS must have deletion protection."
  }
}

variable "db_skip_final_snapshot" {
  type    = bool
  default = false
}

variable "db_apply_immediately" {
  type    = bool
  default = false
}

variable "db_password_version" {
  description = "Increment to rotate the DB master password (RUNBOOK.md)."
  type        = number
  default     = 1
}

variable "db_app_password_version" {
  description = "Increment to rotate the orders_app password (RUNBOOK.md)."
  type        = number
  default     = 1
}

variable "django_secret_key_version" {
  type    = number
  default = 1
}

# ---------------------------------------------------------------- observability
variable "log_retention_days" {
  type = number
}

variable "alarm_email" {
  description = "Optional e-mail subscribed to the alarm topic (confirm the subscription mail)."
  type        = string
  default     = ""
}
