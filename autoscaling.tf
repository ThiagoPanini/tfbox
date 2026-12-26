locals {
  cluster_name = split("/", var.cluster_arn)[1]

  utilization = var.autoscaling == null ? {} : {
    cpu    = { metric = "ECSServiceAverageCPUUtilization", target = var.autoscaling.cpu_target }
    memory = { metric = "ECSServiceAverageMemoryUtilization", target = var.autoscaling.memory_target }
  }

  queue       = var.autoscaling == null ? null : var.autoscaling.queue
  queue_steps = var.autoscaling == null ? null : var.autoscaling.queue_steps

  # AWS reads the bounds of a step as a distance from the threshold of the alarm.
  queue_policies = local.queue_steps == null ? {} : {
    out = {
      cooldown = var.autoscaling.scale_out_cooldown
      steps = [
        for index, step in local.queue_steps.scale_out : {
          lower = step.messages - local.queue_steps.scale_out[0].messages
          upper = try(local.queue_steps.scale_out[index + 1].messages - local.queue_steps.scale_out[0].messages, null)
          add   = step.add
        }
      ]
    }
    in = {
      cooldown = var.autoscaling.scale_in_cooldown
      steps    = [{ lower = null, upper = 0, add = -1 }]
    }
  }
}

# Only a string ties the target to the service. Without the trigger, a service that is replaced
# would leave the target and the policies as they are, and could end up with no scaling.
resource "aws_appautoscaling_target" "this" {
  count = var.autoscaling == null ? 0 : 1

  service_namespace  = "ecs"
  scalable_dimension = "ecs:service:DesiredCount"
  resource_id        = "service/${local.cluster_name}/${aws_ecs_service.autoscaled[0].name}"

  min_capacity = var.autoscaling.min_capacity
  max_capacity = var.autoscaling.max_capacity

  tags = var.tags

  lifecycle {
    replace_triggered_by = [aws_ecs_service.autoscaled[0].id]
  }
}

resource "aws_appautoscaling_policy" "utilization" {
  for_each = { for name, item in local.utilization : name => item if item.target != null }

  name        = "${var.name}-${each.key}"
  policy_type = "TargetTrackingScaling"

  service_namespace  = aws_appautoscaling_target.this[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.this[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.this[0].resource_id

  target_tracking_scaling_policy_configuration {
    target_value       = each.value.target
    scale_in_cooldown  = var.autoscaling.scale_in_cooldown
    scale_out_cooldown = var.autoscaling.scale_out_cooldown

    predefined_metric_specification {
      predefined_metric_type = each.value.metric
    }
  }

  lifecycle {
    replace_triggered_by = [aws_appautoscaling_target.this[0].id]
  }
}

resource "aws_appautoscaling_policy" "requests" {
  count = var.autoscaling == null ? 0 : var.autoscaling.requests_target == null ? 0 : 1

  name        = "${var.name}-requests"
  policy_type = "TargetTrackingScaling"

  service_namespace  = aws_appautoscaling_target.this[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.this[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.this[0].resource_id

  target_tracking_scaling_policy_configuration {
    target_value       = var.autoscaling.requests_target
    scale_in_cooldown  = var.autoscaling.scale_in_cooldown
    scale_out_cooldown = var.autoscaling.scale_out_cooldown

    predefined_metric_specification {
      predefined_metric_type = "ALBRequestCountPerTarget"

      # The load balancer and the target group, each by the end of its ARN. The ARN of the listener has the
      # first one in it: "...:listener/app/<name>/<id>/<listener id>".
      resource_label = "${join("/", slice(split("/", var.load_balancer.rule.listener_arn), 1, 4))}/${aws_lb_target_group.this[0].arn_suffix}"
    }
  }

  # AWS refuses the metric of a target group that the load balancer does not use yet.
  depends_on = [aws_lb_listener_rule.this]

  lifecycle {
    replace_triggered_by = [aws_appautoscaling_target.this[0].id]
  }
}

resource "aws_appautoscaling_policy" "queue" {
  count = local.queue == null ? 0 : 1

  name        = "${var.name}-queue"
  policy_type = "TargetTrackingScaling"

  service_namespace  = aws_appautoscaling_target.this[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.this[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.this[0].resource_id

  target_tracking_scaling_policy_configuration {
    target_value       = local.queue.backlog_per_task
    scale_in_cooldown  = var.autoscaling.scale_in_cooldown
    scale_out_cooldown = var.autoscaling.scale_out_cooldown

    customized_metric_specification {
      metrics {
        id          = "visible"
        return_data = false

        metric_stat {
          stat = "Sum"

          metric {
            namespace   = "AWS/SQS"
            metric_name = "ApproximateNumberOfMessagesVisible"

            dimensions {
              name  = "QueueName"
              value = local.queue.name
            }
          }
        }
      }

      # Not the RunningTaskCount of the AWS example: it only exists in a cluster with Container
      # Insights, and without it the policy is accepted and never scales.
      metrics {
        id          = "tasks"
        return_data = false

        metric_stat {
          stat = "Average"

          metric {
            namespace   = "AWS/ECS"
            metric_name = "LiveTaskCount"

            dimensions {
              name  = "ClusterName"
              value = local.cluster_name
            }

            dimensions {
              name  = "ServiceName"
              value = var.name
            }
          }
        }
      }

      metrics {
        id          = "backlog"
        expression  = "visible / tasks"
        return_data = true
      }
    }
  }

  lifecycle {
    replace_triggered_by = [aws_appautoscaling_target.this[0].id]
  }
}

resource "aws_appautoscaling_policy" "queue_steps" {
  for_each = local.queue_policies

  name        = "${var.name}-queue-${each.key}"
  policy_type = "StepScaling"

  service_namespace  = aws_appautoscaling_target.this[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.this[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.this[0].resource_id

  # AWS fills in what is left out here, and the next plan would show it as a change.
  step_scaling_policy_configuration {
    adjustment_type         = "ChangeInCapacity"
    metric_aggregation_type = "Maximum"
    cooldown                = each.value.cooldown

    dynamic "step_adjustment" {
      for_each = each.value.steps

      content {
        metric_interval_lower_bound = step_adjustment.value.lower
        metric_interval_upper_bound = step_adjustment.value.upper
        scaling_adjustment          = step_adjustment.value.add
      }
    }
  }

  lifecycle {
    replace_triggered_by = [aws_appautoscaling_target.this[0].id]
  }
}

resource "aws_cloudwatch_metric_alarm" "queue_out" {
  count = local.queue_steps == null ? 0 : 1

  alarm_name        = "${var.name}-queue-out"
  alarm_description = "Adds tasks to the ECS service ${var.name} while messages wait in the queue ${local.queue_steps.name}."
  alarm_actions     = [aws_appautoscaling_policy.queue_steps["out"].arn]

  namespace   = "AWS/SQS"
  metric_name = "ApproximateNumberOfMessagesVisible"
  dimensions  = { QueueName = local.queue_steps.name }
  statistic   = "Maximum"
  period      = 60

  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = local.queue_steps.scale_out[0].messages
  evaluation_periods  = 1

  # SQS publishes nothing about a queue that has gone unused for hours.
  treat_missing_data = "notBreaching"

  tags = var.tags
}

# A task that receives a message takes it out of the visible ones, so a queue with no visible
# message may still have work in progress.
resource "aws_cloudwatch_metric_alarm" "queue_in" {
  count = local.queue_steps == null ? 0 : 1

  alarm_name        = "${var.name}-queue-in"
  alarm_description = "Removes tasks from the ECS service ${var.name} while the queue ${local.queue_steps.name} is empty. It is normal for it to stay in alarm."
  alarm_actions     = [aws_appautoscaling_policy.queue_steps["in"].arn]

  dynamic "metric_query" {
    for_each = {
      visible     = "ApproximateNumberOfMessagesVisible"
      in_progress = "ApproximateNumberOfMessagesNotVisible"
    }

    content {
      id          = metric_query.key
      return_data = false

      metric {
        namespace   = "AWS/SQS"
        metric_name = metric_query.value
        dimensions  = { QueueName = local.queue_steps.name }
        stat        = "Maximum"
        period      = 60
      }
    }
  }

  metric_query {
    id          = "unfinished"
    expression  = "visible + in_progress"
    label       = "Messages that wait or are in progress"
    return_data = true
  }

  comparison_operator = "LessThanOrEqualToThreshold"
  threshold           = 0
  evaluation_periods  = 5
  treat_missing_data  = "notBreaching"

  tags = var.tags
}
