/**
 * Creates an ECS service on Fargate, with the task definition of its single
 * container and its log group, and optionally the image and a security group. The
 * cluster, the subnets and the roles come from outside.
 *
 * `image` runs a ready image, and nothing else is needed. `build` takes a directory
 * with a Dockerfile: the module creates an ECR repository with the name of the
 * service, builds the image on the machine that runs `terraform apply` and sends it.
 * The repository goes away with the service, along with every image in it, and it
 * never changes its encryption key: choose `build.kms_key_arn` from the start.
 *
 * To build, that machine needs Docker with Buildx and a running daemon, `python3`,
 * and access to ECR and to the registries the Dockerfile pulls from. A Dockerfile
 * with `RUN` also needs emulation when the machine is of another architecture than
 * `cpu_architecture`. The module logs in to ECR by itself, with a password that never
 * reaches the state. A plan does not need Docker, only the permission
 * `ecr:GetAuthorizationToken`.
 *
 * The image is only built again when what it is made from changes: the Dockerfile,
 * the build arguments, the architecture, or the files of the directory, except the
 * ones in `build.exclude_patterns`. The permissions of a file do not count, and
 * neither does a new release of the base image. For the base image, pin its digest
 * in the `FROM` and update it there, or change a value in `build.args`, which builds
 * again from the current release.
 *
 * If an image disappears from the repository, send it again with the option
 * `-replace='module.<name>.terraform_data.image[0]'`. That does not update an image
 * that is still there.
 *
 * Terraform owns the deployment. A change to the image or to a setting of the
 * task registers a new revision of the task definition and deploys it. The new
 * tasks start before the old ones stop, and when they do not stay up the service
 * goes back to the previous revision. The apply waits for the deployment and
 * fails along with it. What changes outside Terraform, such as the number of
 * tasks, shows up in the plan, and the next apply undoes it. Any change to the
 * service, even to the number of tasks, starts a deployment.
 *
 * With `autoscaling`, Terraform only sets the number of tasks that a new service
 * starts with, and Application Auto Scaling owns it from then on. The first
 * scaling of an ECS service in an account creates a service-linked role, and
 * whoever applies it needs permission for `iam:CreateServiceLinkedRole`.
 *
 * A worker can follow the size of an SQS queue in one of two ways. `queue` keeps
 * the messages that wait for each task at a target, and never goes below one task.
 * `queue_steps` lets the worker have no tasks while the queue is empty, and takes a
 * few minutes to start one when a message arrives, or up to 15 when the queue went
 * unused for more than six hours. In both, a task can be stopped in the middle of a
 * message, which goes back to the queue. The use of CPU and memory only scales a
 * service that already has tasks.
 *
 * Turning the scaling on or off changes the address of the service inside the
 * module, and Terraform would destroy the service and create another. To keep a
 * service that already exists, add a `moved` block next to the call of the module.
 * This one turns the scaling on. To turn it off, swap the two addresses, and the
 * service goes to `desired_count`:
 *
 * ```hcl
 * moved {
 *   from = module.orders.aws_ecs_service.this[0]
 *   to   = module.orders.aws_ecs_service.autoscaled[0]
 * }
 * ```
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
 * the task definition, the log group, `/ecs/<name>`, and the image repository do not
 * belong to a cluster. With `build`, it must also be lowercase, as ECR requires.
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

  # Only one of the two exists.
  service = one(concat(aws_ecs_service.this, aws_ecs_service.autoscaled))
}

resource "aws_ecs_service" "this" {
  count = var.autoscaling == null ? 1 : 0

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

# The same service, in a block of its own because ignore_changes accepts no condition.
# Both blocks must have the same arguments, and the unit test compares them. Only depends_on is
# out of its reach.
resource "aws_ecs_service" "autoscaled" {
  count = var.autoscaling == null ? 0 : 1

  name            = var.name
  cluster         = var.cluster_arn
  task_definition = aws_ecs_task_definition.this.arn
  desired_count   = var.autoscaling.min_capacity

  dynamic "capacity_provider_strategy" {
    for_each = var.capacity_provider_strategy

    content {
      capacity_provider = capacity_provider_strategy.value.capacity_provider
      base              = capacity_provider_strategy.value.base
      weight            = capacity_provider_strategy.value.weight
    }
  }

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

  health_check_grace_period_seconds = var.load_balancer == null ? null : var.load_balancer.health_check_grace_period_seconds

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

  depends_on = [
    aws_vpc_security_group_egress_rule.this,
    aws_vpc_security_group_ingress_rule.this,
  ]

  # The scaling owns the number of tasks after the creation.
  lifecycle {
    ignore_changes = [desired_count]
  }
}
