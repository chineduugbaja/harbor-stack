# Production. Guard rails in infra/live/variables.tf refuse to plan if Multi-AZ,
# deletion protection or >=14 days of PITR are switched off here.
environment    = "production"
aws_region     = "eu-west-2"
aws_account_id = "222222222222" # replace: production account

# Images are built once and pushed to the staging/tooling account's ECR; production
# pulls the very same digests (cross-account pull allowed by the repo policy).
ecr_registry_id = "111111111111"

vpc_cidr                    = "10.20.0.0/16"
nat_gateway_count           = 0
interface_endpoint_az_count = 2 # endpoint ENI in every AZ: no cross-AZ dependency

domain_name     = "api.example.com"     # replace
route53_zone_id = "Z0000000000PRODUCTN" # replace

alb_access_logs_enabled = true

services = {
  orders-api = { cpu = 512, memory = 1024, min_count = 2, max_count = 6 }
  notify-svc = { cpu = 256, memory = 512, min_count = 2, max_count = 4 }
}
enable_execute_command = false

db_instance_class        = "db.t4g.small"
db_multi_az              = true
db_backup_retention_days = 35 # maximum PITR window; reasoning in README.md#backups
db_deletion_protection   = true
db_skip_final_snapshot   = false
db_apply_immediately     = false # changes wait for the maintenance window

log_retention_days = 90
alarm_email        = "oncall@example.com" # replace
