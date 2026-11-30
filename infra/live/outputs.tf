output "url" {
  value = module.alb.url
}

output "alb_dns_name" {
  value = module.alb.dns_name
}

output "ecs_cluster_name" {
  value = aws_ecs_cluster.this.name
}

output "services" {
  description = "Consumed by scripts/verify-release.sh and scripts/rollback.sh."
  value = {
    orders-api = {
      service_name        = module.orders_api.service_name
      task_definition_arn = module.orders_api.task_definition_arn
      family              = module.orders_api.task_definition_family
      log_group           = module.orders_api.log_group_name
    }
    notify-svc = {
      service_name        = module.notify_svc.service_name
      task_definition_arn = module.notify_svc.task_definition_arn
      family              = module.notify_svc.task_definition_family
      log_group           = module.notify_svc.log_group_name
    }
  }
}

output "image_tag" {
  value = var.image_tag
}

output "db_instance_identifier" {
  value = module.database.instance_identifier
}

output "db_address" {
  value = module.database.address
}

output "db_master_secret_arn" {
  value = module.database.master_secret_arn
}

output "db_app_secret_arn" {
  value = module.database.app_secret_arn
}

output "db_secret_arn" {
  description = "Deprecated alias for db_master_secret_arn."
  value       = module.database.master_secret_arn
}

output "alarm_topic_arn" {
  value = aws_sns_topic.alarms.arn
}

output "dashboard_url" {
  value = "https://${local.region}.console.aws.amazon.com/cloudwatch/home?region=${local.region}#dashboards/dashboard/${aws_cloudwatch_dashboard.main.dashboard_name}"
}
