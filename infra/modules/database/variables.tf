variable "name" {
  description = "Name prefix, e.g. orders-staging. Used as the RDS identifier."
  type        = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  description = "Private data-tier subnets (at least two AZs)."
  type        = list(string)
}

variable "kms_key_arn" {
  description = "CMK for storage, the credentials secret and exported logs."
  type        = string
}

variable "engine_version" {
  type    = string
  default = "8.4"
}

variable "instance_class" {
  type = string
}

variable "allocated_storage_gb" {
  type    = number
  default = 20
}

variable "max_allocated_storage_gb" {
  description = "Upper bound for storage autoscaling."
  type        = number
  default     = 100
}

variable "multi_az" {
  type = bool
}

variable "backup_retention_days" {
  description = "Automated backup / point-in-time-restore window (1-35 days)."
  type        = number
  validation {
    condition     = var.backup_retention_days >= 1 && var.backup_retention_days <= 35
    error_message = "Automated backups must be enabled (1-35 days)."
  }
}

variable "backup_window" {
  description = "Daily UTC window for automated snapshots (low traffic)."
  type        = string
  default     = "02:00-03:00"
}

variable "maintenance_window" {
  description = "Weekly UTC window; must not overlap backup_window."
  type        = string
  default     = "sun:03:30-sun:04:30"
}

variable "deletion_protection" {
  type = bool
}

variable "skip_final_snapshot" {
  type = bool
}

variable "apply_immediately" {
  description = "Apply modifications now instead of in the maintenance window."
  type        = bool
  default     = false
}

variable "db_name" {
  type    = string
  default = "orders"
}

variable "master_username" {
  type    = string
  default = "orders_admin"
}

variable "app_username" {
  description = "Least-privilege MySQL user for orders-api (DML+DDL on the app database only)."
  type        = string
  default     = "orders_app"
}

variable "password_version" {
  description = "Bump to rotate the master password (see RUNBOOK.md). The value itself never touches state."
  type        = number
  default     = 1
}

variable "app_password_version" {
  description = "Bump to rotate the app user password (see RUNBOOK.md)."
  type        = number
  default     = 1
}

variable "secret_recovery_window_days" {
  type    = number
  default = 7
}

variable "log_retention_days" {
  type    = number
  default = 30
}
