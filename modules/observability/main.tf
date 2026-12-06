# Alarms -> SNS -> email, one dashboard, and a monthly cost budget.
# Every resource name/dimension comes from module inputs, so nothing here
# breaks when the ALB or ASG is recreated.

data "aws_region" "current" {}

locals {
  region = data.aws_region.current.region

  alarms = {
    alb-5xx = {
      description = "Targets returned 5xx responses"
      namespace   = "AWS/ApplicationELB"
      metric      = "HTTPCode_Target_5XX_Count"
      stat        = "Sum"
      period      = 300
      eval        = 1
      op          = "GreaterThanThreshold"
      threshold   = 5
      dimensions  = { LoadBalancer = var.alb_arn_suffix }
    }
    alb-p95-latency = {
      description = "p95 target response time above 2s"
      namespace   = "AWS/ApplicationELB"
      metric      = "TargetResponseTime"
      stat        = "p95"
      period      = 300
      eval        = 2
      op          = "GreaterThanThreshold"
      threshold   = 2
      dimensions  = { LoadBalancer = var.alb_arn_suffix }
    }
    alb-unhealthy-hosts = {
      description = "At least one target is failing health checks"
      namespace   = "AWS/ApplicationELB"
      metric      = "UnHealthyHostCount"
      stat        = "Maximum"
      period      = 60
      eval        = 3
      op          = "GreaterThanThreshold"
      threshold   = 0
      dimensions  = { LoadBalancer = var.alb_arn_suffix, TargetGroup = var.target_group_arn_suffix }
    }
    asg-cpu-high = {
      description = "ASG average CPU above 80% (scaling may not be keeping up)"
      namespace   = "AWS/EC2"
      metric      = "CPUUtilization"
      stat        = "Average"
      period      = 300
      eval        = 3
      op          = "GreaterThanThreshold"
      threshold   = 80
      dimensions  = { AutoScalingGroupName = var.asg_name }
    }
    rds-cpu-high = {
      description = "RDS CPU above 80%"
      namespace   = "AWS/RDS"
      metric      = "CPUUtilization"
      stat        = "Average"
      period      = 300
      eval        = 3
      op          = "GreaterThanThreshold"
      threshold   = 80
      dimensions  = { DBInstanceIdentifier = var.db_instance_id }
    }
    rds-free-storage-low = {
      description = "RDS free storage below 2 GB"
      namespace   = "AWS/RDS"
      metric      = "FreeStorageSpace"
      stat        = "Minimum"
      period      = 300
      eval        = 1
      op          = "LessThanThreshold"
      threshold   = 2147483648
      dimensions  = { DBInstanceIdentifier = var.db_instance_id }
    }
    worker-errors = {
      description = "Quiz worker Lambda is erroring"
      namespace   = "AWS/Lambda"
      metric      = "Errors"
      stat        = "Sum"
      period      = 300
      eval        = 1
      op          = "GreaterThanThreshold"
      threshold   = 3
      dimensions  = { FunctionName = var.worker_function_name }
    }
    trigger-errors = {
      description = "Upload trigger Lambda is erroring (jobs are not being enqueued)"
      namespace   = "AWS/Lambda"
      metric      = "Errors"
      stat        = "Sum"
      period      = 300
      eval        = 1
      op          = "GreaterThanThreshold"
      threshold   = 0
      dimensions  = { FunctionName = var.trigger_function_name }
    }
    queue-oldest-message-age = {
      description = "Jobs waiting more than 10 minutes: worker is stuck or throttled"
      namespace   = "AWS/SQS"
      metric      = "ApproximateAgeOfOldestMessage"
      stat        = "Maximum"
      period      = 300
      eval        = 2
      op          = "GreaterThanThreshold"
      threshold   = 600
      dimensions  = { QueueName = var.queue_name }
    }
    dlq-not-empty = {
      description = "Quiz jobs failed all retries and landed in the DLQ. See docs/runbooks/dlq-redrive.md"
      namespace   = "AWS/SQS"
      metric      = "ApproximateNumberOfMessagesVisible"
      stat        = "Maximum"
      period      = 300
      eval        = 1
      op          = "GreaterThanThreshold"
      threshold   = 0
      dimensions  = { QueueName = var.dlq_name }
    }
    quiz-invalid-output = {
      description = "Model returned output that failed schema validation"
      namespace   = var.metrics_namespace
      metric      = "QuizValidationFailed"
      stat        = "Sum"
      period      = 900
      eval        = 1
      op          = "GreaterThanThreshold"
      threshold   = 2
      dimensions  = {}
    }
  }
}

resource "aws_sns_topic" "alerts" {
  name = "${var.name}-alerts"
}

resource "aws_sns_topic_subscription" "email" {
  for_each  = toset(var.alert_emails)
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = each.value
}

resource "aws_cloudwatch_metric_alarm" "this" {
  for_each = local.alarms

  alarm_name          = "${var.name}-${each.key}"
  alarm_description   = each.value.description
  namespace           = each.value.namespace
  metric_name         = each.value.metric
  extended_statistic  = startswith(each.value.stat, "p") ? each.value.stat : null
  statistic           = startswith(each.value.stat, "p") ? null : each.value.stat
  period              = each.value.period
  evaluation_periods  = each.value.eval
  comparison_operator = each.value.op
  threshold           = each.value.threshold
  dimensions          = each.value.dimensions
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# ---------------------------------------------------------------- Budget
resource "aws_budgets_budget" "monthly" {
  count        = var.monthly_budget_usd > 0 ? 1 : 0
  name         = "${var.name}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  cost_filter {
    name   = "TagKeyValue"
    values = [format("user:Project$%s", var.project_tag)]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = var.alert_emails
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = var.alert_emails
  }
}

# ---------------------------------------------------------------- Dashboard
resource "aws_cloudwatch_dashboard" "this" {
  dashboard_name = "${var.name}-overview"

  dashboard_body = jsonencode({
    widgets = [
      {
        type = "metric", x = 0, y = 0, width = 12, height = 6
        properties = {
          title = "ALB requests / 5xx", region = local.region, view = "timeSeries", period = 300
          metrics = [
            ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", var.alb_arn_suffix, { stat = "Sum" }],
            [".", "HTTPCode_Target_5XX_Count", ".", ".", { stat = "Sum" }],
            [".", "HTTPCode_ELB_4XX_Count", ".", ".", { stat = "Sum" }],
          ]
        }
      },
      {
        type = "metric", x = 12, y = 0, width = 12, height = 6
        properties = {
          title = "ALB latency p50 / p95", region = local.region, view = "timeSeries", period = 300
          metrics = [
            ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", var.alb_arn_suffix, { stat = "p50" }],
            ["...", { stat = "p95" }],
          ]
        }
      },
      {
        type = "metric", x = 0, y = 6, width = 8, height = 6
        properties = {
          title = "ASG CPU / in-service", region = local.region, view = "timeSeries", period = 300
          metrics = [
            ["AWS/EC2", "CPUUtilization", "AutoScalingGroupName", var.asg_name, { stat = "Average" }],
            ["AWS/AutoScaling", "GroupInServiceInstances", "AutoScalingGroupName", var.asg_name, { stat = "Average", yAxis = "right" }],
          ]
        }
      },
      {
        type = "metric", x = 8, y = 6, width = 8, height = 6
        properties = {
          title = "RDS CPU / connections", region = local.region, view = "timeSeries", period = 300
          metrics = [
            ["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", var.db_instance_id, { stat = "Average" }],
            [".", "DatabaseConnections", ".", ".", { stat = "Average", yAxis = "right" }],
          ]
        }
      },
      {
        type = "metric", x = 16, y = 6, width = 8, height = 6
        properties = {
          title = "Quiz pipeline: generated vs failed", region = local.region, view = "timeSeries", period = 300
          metrics = [
            [var.metrics_namespace, "QuizGenerated", { stat = "Sum" }],
            [".", "QuizValidationFailed", { stat = "Sum" }],
          ]
        }
      },
      {
        type = "metric", x = 0, y = 12, width = 12, height = 6
        properties = {
          title = "Lambda errors / throttles / duration", region = local.region, view = "timeSeries", period = 300
          metrics = [
            ["AWS/Lambda", "Errors", "FunctionName", var.trigger_function_name, { stat = "Sum", label = "trigger errors" }],
            ["...", var.worker_function_name, { stat = "Sum", label = "worker errors" }],
            [".", "Throttles", ".", ".", { stat = "Sum", label = "worker throttles" }],
            [".", "Duration", ".", ".", { stat = "p95", label = "worker p95 ms", yAxis = "right" }],
          ]
        }
      },
      {
        type = "metric", x = 12, y = 12, width = 12, height = 6
        properties = {
          title = "SQS depth / oldest age / DLQ", region = local.region, view = "timeSeries", period = 300
          metrics = [
            ["AWS/SQS", "ApproximateNumberOfMessagesVisible", "QueueName", var.queue_name, { stat = "Maximum", label = "queue depth" }],
            [".", "ApproximateAgeOfOldestMessage", ".", ".", { stat = "Maximum", label = "oldest age (s)", yAxis = "right" }],
            [".", "ApproximateNumberOfMessagesVisible", ".", var.dlq_name, { stat = "Maximum", label = "DLQ" }],
          ]
        }
      },
      {
        type = "alarm", x = 0, y = 18, width = 24, height = 4
        properties = {
          title  = "Alarm status"
          alarms = [for a in aws_cloudwatch_metric_alarm.this : a.arn]
        }
      },
    ]
  })
}
