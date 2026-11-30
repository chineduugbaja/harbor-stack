variable "name" {
  description = "Environment name prefix, e.g. orders-staging."
  type        = string
}

variable "service_name" {
  description = "Service/container name, e.g. orders-api."
  type        = string
}

variable "cluster_arn" {
  type = string
}

variable "cluster_name" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  description = "Private app-tier subnets."
  type        = list(string)
}

# ---------------------------------------------------------------- container
variable "image" {
  description = "Full image reference: <ecr repo url>:<tag>. Tags are immutable git SHAs."
  type        = string
}

variable "ecr_repository_arn" {
  description = "Repository the execution role may pull from (and nothing else)."
  type        = string
}

variable "container_port" {
  type = number
}

variable "cpu" {
  type    = number
  default = 256
}

variable "memory" {
  type    = number
  default = 512
}

variable "cpu_architecture" {
  type    = string
  default = "X86_64"
}

variable "environment" {
  description = "Plain (non-secret) environment variables."
  type        = map(string)
  default     = {}
}

variable "secrets" {
  description = "Env var name => Secrets Manager valueFrom (ARN or ARN:json-key::). Injected by ECS at task start."
  type        = map(string)
  default     = {}
}

variable "secret_arns" {
  description = "Secret ARNs the execution role may read (must cover everything in var.secrets)."
  type        = list(string)
  default     = []
}

variable "kms_key_arn" {
  description = "CMK encrypting the log group and the secrets."
  type        = string
}

variable "log_retention_days" {
  type = number
}

variable "enable_execute_command" {
  description = "Allow `aws ecs execute-command` (debug shells). Keep off in production."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------- scaling
variable "min_count" {
  type = number
}

variable "max_count" {
  type = number
}

variable "cpu_target_percent" {
  description = "Target-tracking autoscaling on average CPU."
  type        = number
  default     = 60
}

variable "health_check_grace_period_seconds" {
  type    = number
  default = 30
}

# ---------------------------------------------------------------- load balancing
variable "alb_listener_arn" {
  type = string
}

variable "alb_security_group_id" {
  type = string
}

variable "alb_arn_suffix" {
  type = string
}

variable "listener_rule_priority" {
  type = number
}

variable "path_patterns" {
  description = "ALB path patterns forwarded to this service, e.g. [\"/orders\", \"/orders/*\"]."
  type        = list(string)
}

variable "health_check_path" {
  type    = string
  default = "/health"
}

# ---------------------------------------------------------------- egress
variable "vpc_endpoints_security_group_id" {
  type = string
}

variable "s3_prefix_list_id" {
  type = string
}

variable "allow_internet_egress" {
  description = "Allow HTTPS to 0.0.0.0/0 (only meaningful with a NAT gateway)."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------- alarms
variable "alarm_topic_arn" {
  type = string
}

variable "five_xx_rate_threshold_percent" {
  type    = number
  default = 5
}

variable "five_xx_min_requests_per_minute" {
  description = "Ignore the 5xx rate below this traffic level (1 error in 2 requests is not an incident)."
  type        = number
  default     = 10
}

variable "cpu_alarm_threshold_percent" {
  type    = number
  default = 80
}
