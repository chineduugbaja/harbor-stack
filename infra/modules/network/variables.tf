variable "name" {
  description = "Name prefix for all resources, e.g. orders-staging."
  type        = string
}

variable "cidr_block" {
  description = "VPC CIDR. A /16 leaves room for three /24 tiers per AZ."
  type        = string
}

variable "az_count" {
  description = "Number of availability zones to span."
  type        = number
  default     = 2
  validation {
    condition     = var.az_count >= 2
    error_message = "At least two AZs are required for the ALB and for RDS subnet groups."
  }
}

variable "nat_gateway_count" {
  description = "0 = no internet egress from private subnets (AWS APIs via VPC endpoints only), 1 = single shared NAT, N = one NAT per AZ."
  type        = number
  default     = 0
  validation {
    condition     = var.nat_gateway_count >= 0 && var.nat_gateway_count <= var.az_count
    error_message = "nat_gateway_count must be between 0 and az_count."
  }
}

variable "interface_endpoint_az_count" {
  description = "How many AZs get an ENI for each interface VPC endpoint. 1 halves endpoint cost (staging); use az_count for AZ-independent production."
  type        = number
  default     = 2
  validation {
    condition     = var.interface_endpoint_az_count >= 1 && var.interface_endpoint_az_count <= var.az_count
    error_message = "interface_endpoint_az_count must be between 1 and az_count."
  }
}

variable "interface_endpoints" {
  description = "AWS services reached privately from the app subnets."
  type        = list(string)
  default     = ["ecr.api", "ecr.dkr", "logs", "secretsmanager"]
}

variable "enable_flow_logs" {
  description = "Ship VPC flow logs to CloudWatch Logs."
  type        = bool
  default     = true
}

variable "flow_log_retention_days" {
  type    = number
  default = 30
}

variable "kms_key_arn" {
  description = "KMS key used to encrypt the flow log group."
  type        = string
}
