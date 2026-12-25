locals {
  utilization = var.autoscaling == null ? {} : {
    cpu    = { metric = "ECSServiceAverageCPUUtilization", target = var.autoscaling.cpu_target }
    memory = { metric = "ECSServiceAverageMemoryUtilization", target = var.autoscaling.memory_target }
  }
}

# Only a string ties the target to the service. Without the trigger, a service that is replaced
# would leave the target and the policies as they are, and could end up with no scaling.
resource "aws_appautoscaling_target" "this" {
  count = var.autoscaling == null ? 0 : 1

  service_namespace  = "ecs"
  scalable_dimension = "ecs:service:DesiredCount"
  resource_id        = "service/${split("/", var.cluster_arn)[1]}/${aws_ecs_service.autoscaled[0].name}"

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
