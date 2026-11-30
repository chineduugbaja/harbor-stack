variable "name" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "public_subnet_ids" {
  type = list(string)
}

variable "domain_name" {
  description = "Public hostname served by the ALB, e.g. api.staging.example.com."
  type        = string
}

variable "route53_zone_id" {
  description = "Hosted zone that owns domain_name (used for ACM DNS validation and the alias record)."
  type        = string
}

variable "ssl_policy" {
  description = "TLS 1.3 + 1.2 only, forward-secret ciphers."
  type        = string
  default     = "ELBSecurityPolicy-TLS13-1-2-2021-06"
}

variable "deletion_protection" {
  type    = bool
  default = false
}

variable "access_logs_enabled" {
  type    = bool
  default = false
}

variable "access_logs_retention_days" {
  type    = number
  default = 90
}

variable "ingress_cidrs" {
  description = "Who may reach the ALB. Public API: 0.0.0.0/0; narrow for internal-only staging."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}
