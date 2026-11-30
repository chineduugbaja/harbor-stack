# Staging: production-shaped (same modules, two AZs, HTTPS, private subnets)
# but sized and configured for cost. Differences from production are deliberate
# and listed in README.md#environments.
environment    = "staging"
aws_region     = "eu-west-2"
aws_account_id = "111111111111" # replace: staging account

vpc_cidr                    = "10.10.0.0/16"
nat_gateway_count           = 0
interface_endpoint_az_count = 1 # endpoints in one AZ: halves their cost; cross-AZ hop is fine for staging

domain_name     = "api.staging.example.com" # replace
route53_zone_id = "Z0000000000STAGING"      # replace

alb_access_logs_enabled = false

services = {
  orders-api = { cpu = 256, memory = 512, min_count = 1, max_count = 2 }
  notify-svc = { cpu = 256, memory = 512, min_count = 1, max_count = 2 }
}
enable_execute_command = true # debug shells allowed in staging only

db_instance_class        = "db.t4g.micro"
db_multi_az              = false
db_backup_retention_days = 3 # staging data is reproducible; 3 days covers a weekend
db_deletion_protection   = false
db_skip_final_snapshot   = true
db_apply_immediately     = true

log_retention_days = 14
alarm_email        = ""
