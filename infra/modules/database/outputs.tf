output "instance_identifier" {
  value = aws_db_instance.this.identifier
}

output "address" {
  value = aws_db_instance.this.address
}

output "port" {
  value = aws_db_instance.this.port
}

output "db_name" {
  value = aws_db_instance.this.db_name
}

output "master_username" {
  value = aws_db_instance.this.username
}

output "master_secret_arn" {
  description = "Secrets Manager secret holding master {username,password}."
  value       = aws_secretsmanager_secret.master.arn
}

# Alias kept so existing references keep working during the rename.
output "secret_arn" {
  description = "Deprecated alias for master_secret_arn."
  value       = aws_secretsmanager_secret.master.arn
}

output "app_username" {
  value = var.app_username
}

output "app_secret_arn" {
  description = "Secrets Manager secret holding app {username,password}."
  value       = aws_secretsmanager_secret.app.arn
}

output "credentials_version" {
  description = "App credentials version; feed into the task definition so rotation rolls tasks."
  value       = var.app_password_version
  depends_on  = [aws_db_instance.this, aws_secretsmanager_secret_version.app]
}

output "master_credentials_version" {
  description = "Master credentials version (bootstrap / break-glass)."
  value       = var.password_version
  depends_on  = [aws_db_instance.this, aws_secretsmanager_secret_version.master]
}

output "security_group_id" {
  value = aws_security_group.db.id
}
