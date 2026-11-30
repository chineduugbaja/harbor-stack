locals {
  name   = "${var.project}-${var.environment}" # e.g. orders-staging
  region = data.aws_region.current.region
}

# ================================================================ network
module "network" {
  source = "../modules/network"

  name                        = local.name
  cidr_block                  = var.vpc_cidr
  az_count                    = 2
  nat_gateway_count           = var.nat_gateway_count
  interface_endpoint_az_count = var.interface_endpoint_az_count
  interface_endpoints = concat(
    ["ecr.api", "ecr.dkr", "logs", "secretsmanager"],
    var.enable_execute_command ? ["ssmmessages"] : [],
  )
  kms_key_arn             = aws_kms_key.main.arn
  flow_log_retention_days = var.log_retention_days
}

# ================================================================ edge
module "alb" {
  source = "../modules/alb"

  name                = local.name
  vpc_id              = module.network.vpc_id
  public_subnet_ids   = module.network.public_subnet_ids
  domain_name         = var.domain_name
  route53_zone_id     = var.route53_zone_id
  deletion_protection = var.environment == "production"
  access_logs_enabled = var.alb_access_logs_enabled
}

# ================================================================ database
module "database" {
  source = "../modules/database"

  name                     = local.name
  vpc_id                   = module.network.vpc_id
  subnet_ids               = module.network.data_subnet_ids
  kms_key_arn              = aws_kms_key.main.arn
  instance_class           = var.db_instance_class
  multi_az                 = var.db_multi_az
  backup_retention_days    = var.db_backup_retention_days
  deletion_protection      = var.db_deletion_protection
  skip_final_snapshot      = var.db_skip_final_snapshot
  apply_immediately        = var.db_apply_immediately
  password_version         = var.db_password_version
  app_password_version     = var.db_app_password_version
  log_retention_days       = var.log_retention_days
  max_allocated_storage_gb = var.environment == "production" ? 200 : 50
}

# orders-api <-> MySQL is the only path into the database.
resource "aws_vpc_security_group_ingress_rule" "db_from_orders" {
  security_group_id            = module.database.security_group_id
  description                  = "MySQL from orders-api tasks"
  referenced_security_group_id = module.orders_api.security_group_id
  ip_protocol                  = "tcp"
  from_port                    = module.database.port
  to_port                      = module.database.port
}

resource "aws_vpc_security_group_egress_rule" "orders_to_db" {
  security_group_id            = module.orders_api.security_group_id
  description                  = "MySQL to RDS"
  referenced_security_group_id = module.database.security_group_id
  ip_protocol                  = "tcp"
  from_port                    = module.database.port
  to_port                      = module.database.port
}

# ================================================================ app secrets
ephemeral "random_password" "django_secret_key" {
  length  = 64
  special = false
}

resource "aws_secretsmanager_secret" "django_secret_key" {
  #checkov:skip=CKV2_AWS_57:Rotated by bumping django_secret_key_version
  name                    = "${local.name}/orders-api/django-secret-key"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "django_secret_key" {
  secret_id                = aws_secretsmanager_secret.django_secret_key.id
  secret_string_wo         = ephemeral.random_password.django_secret_key.result
  secret_string_wo_version = var.django_secret_key_version
}

# ================================================================ compute
data "aws_ecr_repository" "this" {
  for_each    = var.ecr_repositories
  name        = each.value
  registry_id = var.ecr_registry_id
}

resource "aws_ecs_cluster" "this" {
  name = local.name

  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

module "orders_api" {
  source = "../modules/ecs-service"

  service_name       = "orders-api"
  image              = "${data.aws_ecr_repository.this["orders-api"].repository_url}:${var.image_tag}"
  ecr_repository_arn = data.aws_ecr_repository.this["orders-api"].arn
  container_port     = 8000
  cpu                = var.services["orders-api"].cpu
  memory             = var.services["orders-api"].memory
  min_count          = var.services["orders-api"].min_count
  max_count          = var.services["orders-api"].max_count

  listener_rule_priority = 100
  path_patterns          = ["/orders", "/orders/*"]

  # Startup runs migrations under a lock before gunicorn listens.
  health_check_grace_period_seconds = 60

  environment = {
    DB_HOST              = module.database.address
    DB_PORT              = tostring(module.database.port)
    DB_NAME              = module.database.db_name
    DB_SSL_CA            = "/etc/ssl/certs/rds-global-bundle.pem" # baked into the image
    DJANGO_ALLOWED_HOSTS = var.domain_name
    LOG_LEVEL            = "INFO"
    GUNICORN_WORKERS     = "2"

    # Not read by the app: a new value forces a new task-definition revision,
    # so rotating a secret automatically rolls the tasks onto it.
    DB_CREDENTIALS_VERSION       = tostring(module.database.credentials_version)
    DB_ADMIN_CREDENTIALS_VERSION = tostring(module.database.master_credentials_version)
    DJANGO_SECRET_KEY_VERSION    = tostring(var.django_secret_key_version)
  }
  secrets = {
    # Runtime + migrations (least-privilege on orders.*)
    DB_USER     = "${module.database.app_secret_arn}:username::"
    DB_PASSWORD = "${module.database.app_secret_arn}:password::"
    # Bootstrap only: ensure_db_user creates/grants the app user
    DB_ADMIN_USER     = "${module.database.master_secret_arn}:username::"
    DB_ADMIN_PASSWORD = "${module.database.master_secret_arn}:password::"
    DJANGO_SECRET_KEY = aws_secretsmanager_secret.django_secret_key.arn
  }
  secret_arns = [
    module.database.app_secret_arn,
    module.database.master_secret_arn,
    aws_secretsmanager_secret.django_secret_key.arn,
  ]

  name                            = local.name
  cluster_arn                     = aws_ecs_cluster.this.arn
  cluster_name                    = aws_ecs_cluster.this.name
  vpc_id                          = module.network.vpc_id
  subnet_ids                      = module.network.app_subnet_ids
  kms_key_arn                     = aws_kms_key.main.arn
  log_retention_days              = var.log_retention_days
  enable_execute_command          = var.enable_execute_command
  alb_listener_arn                = module.alb.https_listener_arn
  alb_security_group_id           = module.alb.security_group_id
  alb_arn_suffix                  = module.alb.arn_suffix
  vpc_endpoints_security_group_id = module.network.endpoints_security_group_id
  s3_prefix_list_id               = module.network.s3_prefix_list_id
  allow_internet_egress           = var.nat_gateway_count > 0
  alarm_topic_arn                 = aws_sns_topic.alarms.arn
}

module "notify_svc" {
  source = "../modules/ecs-service"

  service_name       = "notify-svc"
  image              = "${data.aws_ecr_repository.this["notify-svc"].repository_url}:${var.image_tag}"
  ecr_repository_arn = data.aws_ecr_repository.this["notify-svc"].arn
  container_port     = 3000
  cpu                = var.services["notify-svc"].cpu
  memory             = var.services["notify-svc"].memory
  min_count          = var.services["notify-svc"].min_count
  max_count          = var.services["notify-svc"].max_count

  listener_rule_priority = 200
  path_patterns          = ["/notify", "/notify/*"]

  environment = {
    PORT = "3000"
  }

  name                            = local.name
  cluster_arn                     = aws_ecs_cluster.this.arn
  cluster_name                    = aws_ecs_cluster.this.name
  vpc_id                          = module.network.vpc_id
  subnet_ids                      = module.network.app_subnet_ids
  kms_key_arn                     = aws_kms_key.main.arn
  log_retention_days              = var.log_retention_days
  enable_execute_command          = var.enable_execute_command
  alb_listener_arn                = module.alb.https_listener_arn
  alb_security_group_id           = module.alb.security_group_id
  alb_arn_suffix                  = module.alb.arn_suffix
  vpc_endpoints_security_group_id = module.network.endpoints_security_group_id
  s3_prefix_list_id               = module.network.s3_prefix_list_id
  allow_internet_egress           = var.nat_gateway_count > 0
  alarm_topic_arn                 = aws_sns_topic.alarms.arn
}
