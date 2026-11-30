locals {
  identifier = var.name
  log_types  = ["error", "slowquery"]
}

# ---------------------------------------------------------------- credentials
# Ephemeral passwords written via write-only args — never in plan or state.
# Master: RDS admin + bootstrap (ensure_db_user). App: runtime + migrations.
ephemeral "random_password" "master" {
  length = 32

  # RDS MySQL forbids / @ " and spaces in the master password.
  override_special = "!#%^&*()-_=+[]{}:?"
  min_special      = 2
  min_numeric      = 2
}

ephemeral "random_password" "app" {
  length           = 32
  override_special = "!#%^&*()-_=+[]{}:?"
  min_special      = 2
  min_numeric      = 2
}

resource "aws_secretsmanager_secret" "master" {
  #checkov:skip=CKV2_AWS_57:Rotated by bumping password_version (RUNBOOK)
  name                    = "${var.name}/db/master"
  description             = "Master credentials for RDS ${local.identifier}"
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = var.secret_recovery_window_days
}

resource "aws_secretsmanager_secret_version" "master" {
  secret_id = aws_secretsmanager_secret.master.id
  secret_string_wo = jsonencode({
    username = var.master_username
    password = ephemeral.random_password.master.result
  })
  secret_string_wo_version = var.password_version
}

resource "aws_secretsmanager_secret" "app" {
  #checkov:skip=CKV2_AWS_57:Rotated by bumping app_password_version (RUNBOOK)
  name                    = "${var.name}/db/app"
  description             = "App credentials for RDS ${local.identifier} (orders_app)"
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = var.secret_recovery_window_days
}

resource "aws_secretsmanager_secret_version" "app" {
  secret_id = aws_secretsmanager_secret.app.id
  secret_string_wo = jsonencode({
    username = var.app_username
    password = ephemeral.random_password.app.result
  })
  secret_string_wo_version = var.app_password_version
}

# ---------------------------------------------------------------- network
resource "aws_db_subnet_group" "this" {
  name        = local.identifier
  description = "Private data-tier subnets for ${local.identifier}"
  subnet_ids  = var.subnet_ids
}

resource "aws_security_group" "db" {
  name        = "${var.name}-rds"
  description = "MySQL; ingress rules are added per client service"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.name}-rds" }
  # No egress rules: the database never initiates connections.
}

# ---------------------------------------------------------------- parameters
resource "aws_db_parameter_group" "this" {
  name        = "${local.identifier}-mysql84"
  family      = "mysql8.4"
  description = "Hardened MySQL 8.4 parameters for ${local.identifier}"

  parameter {
    name  = "require_secure_transport" # reject non-TLS client connections
    value = "1"
  }
  parameter {
    name  = "slow_query_log"
    value = "1"
  }
  parameter {
    name  = "long_query_time"
    value = "1"
  }
  parameter {
    name  = "log_output"
    value = "FILE" # required for CloudWatch log export
  }
}

# Pre-create the export log groups so we control retention and encryption.
resource "aws_cloudwatch_log_group" "rds" {
  for_each          = toset(local.log_types)
  name              = "/aws/rds/instance/${local.identifier}/${each.value}"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
}

# ---------------------------------------------------------------- instance
resource "aws_db_instance" "this" {
  #checkov:skip=CKV_AWS_161:Password auth via Secrets Manager; IAM DB auth needs token refresh in the app
  #checkov:skip=CKV_AWS_353:Performance/Database Insights listed as a production addition (cost)
  #checkov:skip=CKV_AWS_118:Enhanced monitoring listed as a production addition (cost)
  identifier     = local.identifier
  engine         = "mysql"
  engine_version = var.engine_version
  instance_class = var.instance_class

  db_name                     = var.db_name
  username                    = var.master_username
  password_wo                 = ephemeral.random_password.master.result
  password_wo_version         = var.password_version
  port                        = 3306
  parameter_group_name        = aws_db_parameter_group.this.name
  ca_cert_identifier          = "rds-ca-rsa2048-g1"
  auto_minor_version_upgrade  = true
  allow_major_version_upgrade = false

  # Storage
  storage_type          = "gp3"
  allocated_storage     = var.allocated_storage_gb
  max_allocated_storage = var.max_allocated_storage_gb
  storage_encrypted     = true
  kms_key_id            = var.kms_key_arn

  # Network: private data subnets only, never public.
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false
  multi_az               = var.multi_az

  # Backups / PITR
  backup_retention_period   = var.backup_retention_days
  backup_window             = var.backup_window
  maintenance_window        = var.maintenance_window
  copy_tags_to_snapshot     = true
  delete_automated_backups  = false # keep PITR history even if the instance is deleted
  deletion_protection       = var.deletion_protection
  skip_final_snapshot       = var.skip_final_snapshot
  final_snapshot_identifier = "${local.identifier}-final"

  enabled_cloudwatch_logs_exports = local.log_types
  apply_immediately               = var.apply_immediately

  depends_on = [aws_cloudwatch_log_group.rds]
}
