locals {
  tg_dimensions = {
    LoadBalancer = var.alb_arn_suffix
    TargetGroup  = aws_lb_target_group.this.arn_suffix
  }
  alarm_actions = [var.alarm_topic_arn]
}

# 5xx *rate* returned by this service's targets. Also wired into the ECS
# deployment `alarms` block, so a release that starts failing requests is
# rolled back automatically.
resource "aws_cloudwatch_metric_alarm" "target_5xx_rate" {
  alarm_name          = "${local.family}-5xx-rate"
  alarm_description   = "${var.service_name}: >${var.five_xx_rate_threshold_percent}% of requests returned 5xx for 2 of 3 minutes. See RUNBOOK.md#bad-release."
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.five_xx_rate_threshold_percent
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions

  metric_query {
    id          = "rate"
    label       = "5xx %"
    return_data = true
    expression  = "IF(FILL(requests, 0) >= ${var.five_xx_min_requests_per_minute}, 100 * FILL(errors, 0) / FILL(requests, 0), 0)"
  }

  metric_query {
    id = "errors"
    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "HTTPCode_Target_5XX_Count"
      dimensions  = local.tg_dimensions
      period      = 60
      stat        = "Sum"
    }
  }

  metric_query {
    id = "requests"
    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "RequestCount"
      dimensions  = local.tg_dimensions
      period      = 60
      stat        = "Sum"
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  alarm_name          = "${local.family}-cpu-high"
  alarm_description   = "${var.service_name}: average CPU > ${var.cpu_alarm_threshold_percent}% for 15 minutes (autoscaling at max or not keeping up)."
  namespace           = "AWS/ECS"
  metric_name         = "CPUUtilization"
  dimensions          = { ClusterName = var.cluster_name, ServiceName = aws_ecs_service.this.name }
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  threshold           = var.cpu_alarm_threshold_percent
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "missing"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "unhealthy_targets" {
  alarm_name          = "${local.family}-unhealthy-targets"
  alarm_description   = "${var.service_name}: at least one target failing ALB health checks for 3 minutes."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  dimensions          = local.tg_dimensions
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "no_healthy_targets" {
  alarm_name          = "${local.family}-no-healthy-targets"
  alarm_description   = "${var.service_name}: ZERO healthy targets - the path is down. Page immediately."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HealthyHostCount"
  dimensions          = local.tg_dimensions
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}
