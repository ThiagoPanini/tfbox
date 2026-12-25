/**
 * Creates an ECS service on Fargate, with the task definition of its single
 * container and its log group, and optionally a security group. The cluster, the
 * subnets, the roles and the image come from outside.
 *
 * Terraform owns the deployment. A change to the image or to a setting of the
 * task registers a new revision of the task definition and deploys it. The new
 * tasks start before the old ones stop, and when they do not stay up the service
 * goes back to the previous revision. The apply waits for the deployment and
 * fails along with it. What changes outside Terraform, such as the number of
 * tasks, shows up in the plan, and the next apply undoes it. Any change to the
 * service, even to the number of tasks, starts a deployment.
 *
 * The module grants no permission. ECS uses the execution role to pull the image
 * and to write the logs, and the managed policy `AmazonECSTaskExecutionRolePolicy`
 * covers both. The code of the container uses the task role, and has no AWS
 * credentials without one. Both roles trust `ecs-tasks.amazonaws.com`.
 *
 * To read the values of `secrets`, the execution role also needs
 * `secretsmanager:GetSecretValue` for Secrets Manager and `ssm:GetParameters` for
 * Parameter Store, plus `kms:Decrypt` when they are encrypted with a key of yours.
 *
 * The name must be unique in the account and region, and not only in the cluster:
 * the task definition and the log group, `/ecs/<name>`, do not belong to a cluster.
 *
 * The container has a read-only disk and a writable `/tmp`, which takes its space
 * from the memory of the task. `writable_paths` changes what is writable.
 *
 * ECS Exec opens a terminal in a running container, the only way into it on
 * Fargate. AWS does not support it on a read-only disk, so `enable_execute_command`
 * needs `readonly_root_filesystem = false`, and the module never turns that
 * protection off by itself. The task role needs four permissions, on all resources:
 * `ssmmessages:CreateControlChannel`, `ssmmessages:CreateDataChannel`,
 * `ssmmessages:OpenControlChannel` and `ssmmessages:OpenDataChannel`. In a subnet
 * without a way to the internet, it also needs the VPC endpoint of `ssmmessages`.
 *
 * The tasks have no public IP address. In a public subnet, that leaves them unable
 * to pull the image or to reach AWS, and they never stay up. Use private subnets
 * with a NAT gateway or VPC endpoints, or set `assign_public_ip`.
 *
 * The tasks use existing security groups, one that `security_group` creates for
 * the service, or both, and never the default group of the VPC. The created group
 * only has the rules it is given. Without an egress rule that reaches the image,
 * the tasks cannot pull it and never stay up. An image in ECR takes port 443 to
 * ECR and to S3, where the layers are, and the logs take port 443 to CloudWatch.
 * More rules can be added from outside, through the `security_group_id` output.
 *
 * `port` publishes a port of the container, and only an ingress rule of a security
 * group lets traffic reach it. `load_balancer` registers the tasks in a target group
 * that already exists, of an Application or a Network Load Balancer. The target
 * group must be attached to a load balancer before the service is created, or the
 * creation fails after 4 minutes of retries.
 *
 * Logs never block the application: when CloudWatch is slow, the container keeps
 * running and may lose log lines. The policy of the key in `log_kms_key_arn` must
 * let the CloudWatch Logs service use it.
 */

locals {
  security_group_ids = concat(var.security_group_ids, aws_security_group.this[*].id)
}

resource "aws_ecs_service" "this" {
  name            = var.name
  cluster         = var.cluster_arn
  task_definition = aws_ecs_task_definition.this.arn
  desired_count   = var.desired_count

  # Without a strategy, the service would inherit the one of the cluster, and the next plan would fail.
  dynamic "capacity_provider_strategy" {
    for_each = var.capacity_provider_strategy

    content {
      capacity_provider = capacity_provider_strategy.value.capacity_provider
      base              = capacity_provider_strategy.value.base
      weight            = capacity_provider_strategy.value.weight
    }
  }

  # The provider refuses to change the strategy without it.
  force_new_deployment = true

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = local.security_group_ids
    assign_public_ip = var.assign_public_ip
  }

  enable_execute_command = var.enable_execute_command

  dynamic "load_balancer" {
    for_each = var.load_balancer == null ? [] : [var.load_balancer]

    content {
      target_group_arn = load_balancer.value.target_group_arn
      container_name   = var.name
      container_port   = var.port
    }
  }

  # Only the health checks of a load balancer need it.
  health_check_grace_period_seconds = var.load_balancer == null ? null : var.load_balancer.health_check_grace_period_seconds

  # AWS keeps these when they are left out, and the plan would hide a change made outside Terraform.
  platform_version              = "LATEST"
  availability_zone_rebalancing = "ENABLED"

  deployment_configuration {
    strategy = "ROLLING"
  }

  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  wait_for_steady_state = var.wait_for_steady_state

  enable_ecs_managed_tags = true
  propagate_tags          = "SERVICE"

  tags = var.tags

  # Without the rules of the created group, the first tasks could not pull the image.
  depends_on = [
    aws_vpc_security_group_egress_rule.this,
    aws_vpc_security_group_ingress_rule.this,
  ]
}
