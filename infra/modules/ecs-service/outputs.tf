output "service_name" {
  value = aws_ecs_service.this.name
}

output "task_definition_arn" {
  value = aws_ecs_task_definition.this.arn
}

output "task_definition_family" {
  value = aws_ecs_task_definition.this.family
}

output "security_group_id" {
  value = aws_security_group.service.id
}

output "log_group_name" {
  value = aws_cloudwatch_log_group.this.name
}

output "target_group_arn_suffix" {
  value = aws_lb_target_group.this.arn_suffix
}

output "alarm_names" {
  value = [
    aws_cloudwatch_metric_alarm.target_5xx_rate.alarm_name,
    aws_cloudwatch_metric_alarm.cpu_high.alarm_name,
    aws_cloudwatch_metric_alarm.unhealthy_targets.alarm_name,
    aws_cloudwatch_metric_alarm.no_healthy_targets.alarm_name,
  ]
}
