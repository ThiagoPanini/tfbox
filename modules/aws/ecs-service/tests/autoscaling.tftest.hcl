mock_provider "aws" {}

# A mocked provider only makes these up during the apply, and the container needs the region.
override_resource {
  target          = aws_cloudwatch_log_group.this
  override_during = plan
  values          = { arn = "arn:aws:logs:ca-central-1:123456789012:log-group:/ecs/orders", region = "ca-central-1" }
}

variables {
  name               = "orders"
  cluster_arn        = "arn:aws:ecs:ca-central-1:123456789012:cluster/main"
  subnet_ids         = ["subnet-a", "subnet-b"]
  execution_role_arn = "arn:aws:iam::123456789012:role/orders-execution"
  image              = "public.ecr.aws/docker/library/busybox:1.37"
  security_group_ids = ["sg-orders"]

  # Not a variable of the module: the runs of a service behind an Application Load Balancer share it.
  listener_rule = {
    listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
    hosts        = ["orders.example.com"]
  }
}

run "leaves_the_number_of_tasks_to_the_scaling_on_request" {
  command = plan

  variables {
    desired_count = 5
    autoscaling   = { min_capacity = 2, max_capacity = 10, cpu_target = 60 }
  }

  assert {
    condition     = length(aws_ecs_service.this) == 0 && length(aws_ecs_service.autoscaled) == 1
    error_message = "Only the service that ignores its number of tasks must exist, or Terraform would undo the scaling."
  }

  assert {
    condition     = aws_ecs_service.autoscaled[0].name == "orders" && aws_ecs_service.autoscaled[0].desired_count == 2
    error_message = "The service must start with the minimum of the scaling, and not with desired_count."
  }
}

run "keeps_the_cpu_and_the_memory_of_the_service_at_their_targets" {
  command = plan

  variables {
    autoscaling = { min_capacity = 0, max_capacity = 10, cpu_target = 60, memory_target = 70 }
  }

  assert {
    condition = (
      aws_appautoscaling_target.this[0].service_namespace == "ecs" &&
      aws_appautoscaling_target.this[0].scalable_dimension == "ecs:service:DesiredCount" &&
      aws_appautoscaling_target.this[0].resource_id == "service/main/orders" &&
      aws_appautoscaling_target.this[0].min_capacity == 0 &&
      aws_appautoscaling_target.this[0].max_capacity == 10
    )
    error_message = "The number of tasks of the service must stay between the minimum and the maximum."
  }

  assert {
    condition = {
      for policy in aws_appautoscaling_policy.utilization :
      policy.name => one([
        for item in policy.target_tracking_scaling_policy_configuration :
        "${one(item.predefined_metric_specification).predefined_metric_type} at ${item.target_value}, ${item.scale_in_cooldown}s in, ${item.scale_out_cooldown}s out"
      ])
      } == {
      orders-cpu    = "ECSServiceAverageCPUUtilization at 60, 300s in, 60s out"
      orders-memory = "ECSServiceAverageMemoryUtilization at 70, 300s in, 60s out"
    }
    error_message = "Each target must be a policy of its own, named after the service, that removes tasks more slowly than it adds them."
  }

  assert {
    condition = alltrue([
      for policy in aws_appautoscaling_policy.utilization :
      policy.policy_type == "TargetTrackingScaling" &&
      policy.service_namespace == "ecs" &&
      policy.scalable_dimension == "ecs:service:DesiredCount" &&
      policy.resource_id == "service/main/orders"
    ])
    error_message = "Every policy must track its target and act on the number of tasks of the service."
  }
}

run "tracks_a_single_target_with_its_own_cooldowns" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2, memory_target = 80, scale_in_cooldown = 900, scale_out_cooldown = 0 }
  }

  assert {
    condition = [
      for policy in aws_appautoscaling_policy.utilization :
      one([for item in policy.target_tracking_scaling_policy_configuration : "${policy.name}, ${item.scale_in_cooldown}s in, ${item.scale_out_cooldown}s out"])
    ] == ["orders-memory, 900s in, 0s out"]
    error_message = "A target left out must have no policy, and the cooldowns must be the given ones."
  }
}

run "keeps_the_requests_of_each_task_at_the_target" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
    autoscaling   = { min_capacity = 1, max_capacity = 10, requests_target = 1000, scale_in_cooldown = 600, scale_out_cooldown = 30 }
  }

  override_resource {
    target          = aws_lb_target_group.this
    override_during = plan
    values = {
      arn        = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders-6641/73e2d6bc24d8a067"
      arn_suffix = "targetgroup/orders-6641/73e2d6bc24d8a067"
    }
  }

  assert {
    condition = (
      aws_appautoscaling_policy.requests[0].name == "orders-requests" &&
      aws_appautoscaling_policy.requests[0].policy_type == "TargetTrackingScaling" &&
      aws_appautoscaling_policy.requests[0].service_namespace == "ecs" &&
      aws_appautoscaling_policy.requests[0].scalable_dimension == "ecs:service:DesiredCount" &&
      aws_appautoscaling_policy.requests[0].resource_id == "service/main/orders"
    )
    error_message = "The policy must be named after the service and act on its number of tasks."
  }

  assert {
    condition = one([
      for item in aws_appautoscaling_policy.requests[0].target_tracking_scaling_policy_configuration :
      "${one(item.predefined_metric_specification).predefined_metric_type} at ${item.target_value}, ${item.scale_in_cooldown}s in, ${item.scale_out_cooldown}s out"
    ]) == "ALBRequestCountPerTarget at 1000, 600s in, 30s out"
    error_message = "The policy must keep the requests of each task at the target, with the given cooldowns."
  }

  assert {
    condition = one([
      for item in aws_appautoscaling_policy.requests[0].target_tracking_scaling_policy_configuration :
      one(item.predefined_metric_specification).resource_label
    ]) == "app/main/50dc6c495c0c9188/targetgroup/orders-6641/73e2d6bc24d8a067"
    error_message = "The metric must be the one of the load balancer of the listener and of the target group of the service."
  }

  assert {
    condition     = length(aws_appautoscaling_policy.utilization) == 0
    error_message = "A target left out must have no policy."
  }
}

run "tracks_the_requests_along_with_the_cpu" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
    autoscaling   = { min_capacity = 1, max_capacity = 10, requests_target = 1000, cpu_target = 60 }
  }

  assert {
    condition = (
      aws_appautoscaling_policy.requests[0].name == "orders-requests" &&
      keys(aws_appautoscaling_policy.utilization) == ["cpu"]
    )
    error_message = "Each target must be a policy of its own."
  }
}

# Out of the real apply for being a security boundary: it takes a minimum of one task, and the tests
# never run a container.
run "keeps_the_messages_waiting_per_task_at_the_target" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 1
      max_capacity = 10
      cpu_target   = 60
      queue        = { name = "jobs", backlog_per_task = 100 }
    }
  }

  assert {
    condition = (
      aws_appautoscaling_policy.queue[0].name == "orders-queue" &&
      aws_appautoscaling_policy.queue[0].policy_type == "TargetTrackingScaling" &&
      aws_appautoscaling_policy.queue[0].service_namespace == "ecs" &&
      aws_appautoscaling_policy.queue[0].scalable_dimension == "ecs:service:DesiredCount" &&
      aws_appautoscaling_policy.queue[0].resource_id == "service/main/orders" &&
      one(aws_appautoscaling_policy.queue[0].target_tracking_scaling_policy_configuration).target_value == 100 &&
      one(aws_appautoscaling_policy.queue[0].target_tracking_scaling_policy_configuration).scale_in_cooldown == 300 &&
      one(aws_appautoscaling_policy.queue[0].target_tracking_scaling_policy_configuration).scale_out_cooldown == 60
    )
    error_message = "The policy must track the given number of messages per task, and be named after the service."
  }

  # The task count of AWS/ECS, because the one of Container Insights only exists in a cluster that turns it on.
  assert {
    condition = {
      for query in one(one(aws_appautoscaling_policy.queue[0].target_tracking_scaling_policy_configuration).customized_metric_specification).metrics :
      query.id => try(
        "${one(one(query.metric_stat).metric).namespace} ${one(one(query.metric_stat).metric).metric_name}, ${one(query.metric_stat).stat}, ${join(" ", sort([for dimension in one(one(query.metric_stat).metric).dimensions : "${dimension.name}=${dimension.value}"]))}",
        query.expression
      )
      } == {
      visible = "AWS/SQS ApproximateNumberOfMessagesVisible, Sum, QueueName=jobs"
      tasks   = "AWS/ECS LiveTaskCount, Average, ClusterName=main ServiceName=orders"
      backlog = "visible / tasks"
    }
    error_message = "The metric must be the messages that wait in the queue divided by the tasks of this service."
  }

  assert {
    condition = {
      for query in one(one(aws_appautoscaling_policy.queue[0].target_tracking_scaling_policy_configuration).customized_metric_specification).metrics :
      query.id => query.return_data
    } == { visible = false, tasks = false, backlog = true }
    error_message = "The policy must track the division, and nothing else."
  }

  assert {
    condition = (
      keys(aws_appautoscaling_policy.utilization) == ["cpu"] &&
      length(aws_appautoscaling_policy.queue_steps) == 0 &&
      length(aws_cloudwatch_metric_alarm.queue_out) == 0 &&
      length(aws_cloudwatch_metric_alarm.queue_in) == 0
    )
    error_message = "It must work along with the CPU target, and without the alarms of the steps."
  }
}

run "adds_tasks_in_steps_as_the_queue_grows" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 10

      queue_steps = {
        name = "jobs"
        scale_out = [
          { messages = 1, add = 1 },
          { messages = 100, add = 3 },
          { messages = 500, add = 5 },
        ]
      }
    }
  }

  override_resource {
    target          = aws_appautoscaling_policy.queue_steps["out"]
    override_during = plan
    values          = { arn = "arn:aws:autoscaling:ca-central-1:123456789012:scalingPolicy:out" }
  }

  assert {
    condition = (
      aws_ecs_service.autoscaled[0].desired_count == 0 &&
      aws_appautoscaling_target.this[0].min_capacity == 0 &&
      length(aws_appautoscaling_policy.utilization) == 0
    )
    error_message = "The service must be able to have no tasks at all, and only follow the queue."
  }

  assert {
    condition = (
      aws_appautoscaling_policy.queue_steps["out"].name == "orders-queue-out" &&
      aws_appautoscaling_policy.queue_steps["out"].policy_type == "StepScaling" &&
      aws_appautoscaling_policy.queue_steps["out"].resource_id == "service/main/orders" &&
      one(aws_appautoscaling_policy.queue_steps["out"].step_scaling_policy_configuration).adjustment_type == "ChangeInCapacity" &&
      one(aws_appautoscaling_policy.queue_steps["out"].step_scaling_policy_configuration).metric_aggregation_type == "Maximum" &&
      one(aws_appautoscaling_policy.queue_steps["out"].step_scaling_policy_configuration).cooldown == 60
    )
    error_message = "The policy must add tasks to the ones that run, and send what AWS would otherwise fill in by itself."
  }

  # The bounds are relative to the threshold of the alarm.
  assert {
    condition = toset([
      for step in one(aws_appautoscaling_policy.queue_steps["out"].step_scaling_policy_configuration).step_adjustment :
      "from ${step.metric_interval_lower_bound} to ${coalesce(step.metric_interval_upper_bound, "any")} add ${step.scaling_adjustment}"
    ]) == toset(["from 0 to 99 add 1", "from 99 to 499 add 3", "from 499 to any add 5"])
    error_message = "Each step must go up to the next one, with neither a gap nor an overlap, and the last one must have no end."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.queue_out[0].alarm_name == "orders-queue-out" &&
      aws_cloudwatch_metric_alarm.queue_out[0].namespace == "AWS/SQS" &&
      aws_cloudwatch_metric_alarm.queue_out[0].metric_name == "ApproximateNumberOfMessagesVisible" &&
      aws_cloudwatch_metric_alarm.queue_out[0].dimensions == tomap({ QueueName = "jobs" }) &&
      aws_cloudwatch_metric_alarm.queue_out[0].statistic == "Maximum" &&
      aws_cloudwatch_metric_alarm.queue_out[0].period == 60 &&
      aws_cloudwatch_metric_alarm.queue_out[0].evaluation_periods == 1 &&
      aws_cloudwatch_metric_alarm.queue_out[0].comparison_operator == "GreaterThanOrEqualToThreshold" &&
      aws_cloudwatch_metric_alarm.queue_out[0].threshold == 1 &&
      aws_cloudwatch_metric_alarm.queue_out[0].alarm_actions == toset(["arn:aws:autoscaling:ca-central-1:123456789012:scalingPolicy:out"])
    )
    error_message = "The policy must run as soon as the queue has the messages of the first step."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.queue_out[0].treat_missing_data == "notBreaching"
    error_message = "A queue without metrics, unused for hours, must not start a task."
  }
}

run "removes_one_task_at_a_time_while_the_queue_is_empty" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 10
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  override_resource {
    target          = aws_appautoscaling_policy.queue_steps["in"]
    override_during = plan
    values          = { arn = "arn:aws:autoscaling:ca-central-1:123456789012:scalingPolicy:in" }
  }

  assert {
    condition = (
      aws_appautoscaling_policy.queue_steps["in"].name == "orders-queue-in" &&
      aws_appautoscaling_policy.queue_steps["in"].policy_type == "StepScaling" &&
      aws_appautoscaling_policy.queue_steps["in"].resource_id == "service/main/orders" &&
      one(aws_appautoscaling_policy.queue_steps["in"].step_scaling_policy_configuration).adjustment_type == "ChangeInCapacity" &&
      one(aws_appautoscaling_policy.queue_steps["in"].step_scaling_policy_configuration).metric_aggregation_type == "Maximum" &&
      one(aws_appautoscaling_policy.queue_steps["in"].step_scaling_policy_configuration).cooldown == 300
    )
    error_message = "The policy must remove tasks slowly, and send what AWS would otherwise fill in by itself."
  }

  assert {
    condition = [
      for step in one(aws_appautoscaling_policy.queue_steps["in"].step_scaling_policy_configuration).step_adjustment :
      "from ${coalesce(step.metric_interval_lower_bound, "any")} to ${step.metric_interval_upper_bound} add ${step.scaling_adjustment}"
    ] == ["from any to 0 add -1"]
    error_message = "The policy must remove a single task each time."
  }

  # A message leaves the visible ones as soon as a task receives it.
  assert {
    condition = {
      for query in aws_cloudwatch_metric_alarm.queue_in[0].metric_query :
      query.id => try("${one(query.metric).metric_name} of ${one(query.metric).dimensions.QueueName}, ${one(query.metric).stat} in ${one(query.metric).period}s", query.expression)
      } == {
      visible     = "ApproximateNumberOfMessagesVisible of jobs, Maximum in 60s"
      in_progress = "ApproximateNumberOfMessagesNotVisible of jobs, Maximum in 60s"
      unfinished  = "visible + in_progress"
    }
    error_message = "A message that a task is working on must count, or the task could be stopped in the middle of it."
  }

  assert {
    condition = [
      for query in aws_cloudwatch_metric_alarm.queue_in[0].metric_query : query.id if query.return_data
    ] == ["unfinished"]
    error_message = "The alarm must watch the sum of the messages."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.queue_in[0].alarm_name == "orders-queue-in" &&
      aws_cloudwatch_metric_alarm.queue_in[0].comparison_operator == "LessThanOrEqualToThreshold" &&
      aws_cloudwatch_metric_alarm.queue_in[0].threshold == 0 &&
      aws_cloudwatch_metric_alarm.queue_in[0].evaluation_periods == 5 &&
      aws_cloudwatch_metric_alarm.queue_in[0].treat_missing_data == "notBreaching" &&
      aws_cloudwatch_metric_alarm.queue_in[0].alarm_actions == toset(["arn:aws:autoscaling:ca-central-1:123456789012:scalingPolicy:in"])
    )
    error_message = "The policy must only run after five minutes in a row of an empty queue."
  }
}

run "tags_the_scaling_target" {
  command = plan

  variables {
    tags        = { team = "orders" }
    autoscaling = { min_capacity = 1, max_capacity = 2, cpu_target = 60 }
  }

  assert {
    condition     = aws_appautoscaling_target.this[0].tags == tomap({ team = "orders" })
    error_message = "The scaling target must have the given tags."
  }
}

run "tags_the_alarms_of_the_queue" {
  command = plan

  variables {
    tags = { team = "orders" }
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.queue_out[0].tags == tomap({ team = "orders" }) &&
      aws_cloudwatch_metric_alarm.queue_in[0].tags == tomap({ team = "orders" })
    )
    error_message = "Both alarms must have the given tags."
  }
}

run "identifies_a_service_with_scaling_in_the_same_outputs" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2, cpu_target = 60 }
  }

  override_resource {
    target          = aws_ecs_service.autoscaled
    override_during = plan
    values          = { arn = "arn:aws:ecs:ca-central-1:123456789012:service/main/orders" }
  }

  assert {
    condition = (
      output.name == "orders" &&
      output.arn == "arn:aws:ecs:ca-central-1:123456789012:service/main/orders"
    )
    error_message = "The outputs must identify the service, whichever block it comes from."
  }
}

run "rejects_a_negative_minimum_of_tasks" {
  command = plan

  variables {
    autoscaling = { min_capacity = -1, max_capacity = 2, cpu_target = 60 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_fraction_in_the_minimum_of_tasks" {
  command = plan

  variables {
    autoscaling = { min_capacity = 0.5, max_capacity = 2, cpu_target = 60 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_maximum_of_no_tasks" {
  command = plan

  variables {
    autoscaling = { min_capacity = 0, max_capacity = 0, cpu_target = 60 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_fraction_in_the_maximum_of_tasks" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2.5, cpu_target = 60 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_maximum_below_the_minimum" {
  command = plan

  variables {
    autoscaling = { min_capacity = 3, max_capacity = 2, cpu_target = 60 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_scaling_without_a_target" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_cpu_target_above_100" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2, cpu_target = 101 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_cpu_target_of_zero" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2, cpu_target = 0 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_memory_target_of_zero" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2, memory_target = 0 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_memory_target_above_100" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2, memory_target = 101 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_target_of_no_requests" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
    autoscaling   = { min_capacity = 1, max_capacity = 2, requests_target = 0 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_requests_target_without_a_load_balancer" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2, requests_target = 1000 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_requests_target_for_a_target_group_that_already_exists" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { target_group_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067" }
    autoscaling   = { min_capacity = 1, max_capacity = 2, requests_target = 1000 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_queue_with_a_minimum_of_no_tasks" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue        = { name = "jobs", backlog_per_task = 100 }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_queue_url_in_place_of_its_name" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 1
      max_capacity = 2
      queue        = { name = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs", backlog_per_task = 100 }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_queue_without_a_name" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 1
      max_capacity = 2
      queue        = { name = null, backlog_per_task = 100 }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_backlog_of_no_messages" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 1
      max_capacity = 2
      queue        = { name = "jobs", backlog_per_task = 0 }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_queue_without_a_backlog" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 1
      max_capacity = 2
      queue        = { name = "jobs", backlog_per_task = null }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_along_with_another_target" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      cpu_target   = 60
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_along_with_memory_target" {
  command = plan

  variables {
    autoscaling = {
      min_capacity  = 0
      max_capacity  = 2
      memory_target = 60
      queue_steps   = { name = "jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_along_with_requests_target" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
    autoscaling = {
      min_capacity    = 0
      max_capacity    = 2
      requests_target = 1000
      queue_steps     = { name = "jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_along_with_queue" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 1
      max_capacity = 2
      queue        = { name = "jobs", backlog_per_task = 100 }
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_with_a_queue_arn" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "arn:aws:sqs:ca-central-1:123456789012:jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_without_the_name_of_the_queue" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = null, scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_without_a_step" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_without_the_list_of_steps" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = null }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_step_of_no_messages" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = 0, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_step_of_a_fraction_of_a_message" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1.5, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_step_without_messages" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = null, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_steps_out_of_order" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = 100, add = 1 }, { messages = 100, add = 5 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_step_that_adds_no_task" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = 0 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_step_that_adds_a_fraction_of_a_task" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = 1.5 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_step_without_tasks_to_add" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = null }] }
    }
  }

  expect_failures = [var.autoscaling]
}
