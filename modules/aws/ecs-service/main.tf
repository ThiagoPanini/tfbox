/**
 * Creates an ECS service on Fargate, with the task definition of its single
 * container and its log group. Optionally, it also creates the image and its ECR
 * repository, a security group, what puts the service behind a load balancer, the
 * Cloud Map service where its tasks register, and what scales the number of tasks:
 * the scaling target, its policies and the alarms of a queue. The cluster, the load
 * balancer, the namespace of Cloud Map, the subnets and the roles come from outside.
 *
 * A service behind an Application Load Balancer only needs the listener and the
 * host. The module creates the target group and the listener rule, lets the traffic
 * through the two security groups, and creates the service after all of it. With the
 * modules of this library, and a certificate from the `acm-certificate` one, this is the
 * whole declaration of a cluster, an Application Load Balancer and a service:
 *
 * ```hcl
 * module "cluster" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/ecs-cluster/vX.Y.Z"
 *
 *   name = "main"
 * }
 *
 * module "load_balancer" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/load-balancer/vX.Y.Z"
 *
 *   name       = "main"
 *   type       = "application"
 *   subnet_ids = var.subnet_ids
 *   https      = { certificate_arn = module.certificate.arn }
 *
 *   # Who may connect to the load balancer.
 *   security_group = {
 *     vpc_id = var.vpc_id
 *     ingress_rules = {
 *       clients = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "10.0.0.0/8" }
 *     }
 *   }
 * }
 *
 * module "orders" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/ecs-service/vX.Y.Z"
 *
 *   name               = "orders"
 *   cluster_arn        = module.cluster.arn
 *   subnet_ids         = var.subnet_ids
 *   execution_role_arn = var.execution_role_arn
 *   image              = "123456789012.dkr.ecr.us-east-1.amazonaws.com/orders:1.4.0"
 *   port               = 8080
 *
 *   # Lets the tasks out to the image and to the logs.
 *   security_group = {
 *     vpc_id = var.vpc_id
 *     egress_rules = {
 *       https = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "0.0.0.0/0" }
 *     }
 *   }
 *
 *   load_balancer = {
 *     rule           = { listener_arn = module.load_balancer.https_listener_arn, hosts = ["orders.example.com"] }
 *     security_group = { id = module.load_balancer.security_group_id }
 *   }
 * }
 * ```
 *
 * In a Network Load Balancer, each port serves a single service, so the listener
 * belongs to the service, and takes the place of the rule. This one decrypts TLS in
 * the load balancer. Without `protocol` and `certificate_arn`, it is plain TCP:
 *
 * ```hcl
 * load_balancer = {
 *   security_group = { id = module.load_balancer.security_group_id }
 *   listener = {
 *     load_balancer_arn = module.load_balancer.arn
 *     port              = 6380
 *     protocol          = "TLS"
 *     certificate_arn   = module.certificate.arn
 *   }
 * }
 * ```
 *
 * The service only takes ARNs and IDs, so the load balancer can be in another state
 * and serve many services. One with a domain that the certificate of the listener does
 * not cover adds its own, such as another one from `acm-certificate`, to the listener
 * of an Application Load Balancer. Whoever applies the service needs permission in
 * Elastic Load Balancing, for the target group and the rule, with that certificate, or
 * the listener, and in the security group of the load balancer, which receives a rule.
 *
 * An HTTP API of the `api-gateway` module can be in front of a service, with a load
 * balancer or without one. Behind a load balancer, the `orders` service above does not
 * change. The load balancer, which stays internal, gets `ingress_rules = {}` in place
 * of the `clients` rule, because the API writes the rule that lets it in, and its
 * certificate must come from a public authority: the documentation of the
 * `load-balancer` module shows that declaration. Without a load balancer,
 * `service_discovery` registers each task in a namespace of AWS Cloud Map, where the
 * API finds it. That takes `service_discovery = { name = "shop.internal", vpc_id = var.vpc_id }`
 * in the `cluster` above. This is a `portal` service registered there, and the API in
 * front of both services:
 *
 * ```hcl
 * module "portal" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/ecs-service/vX.Y.Z"
 *
 *   name               = "portal"
 *   cluster_arn        = module.cluster.arn
 *   subnet_ids         = var.subnet_ids
 *   execution_role_arn = var.execution_role_arn
 *   image              = "123456789012.dkr.ecr.us-east-1.amazonaws.com/portal:2.0.0"
 *
 *   # What service_discovery requires.
 *   port         = 8080
 *   health_check = { command = ["CMD-SHELL", "curl -f http://localhost:8080/health || exit 1"] }
 *
 *   # Time for the application to keep answering for a while after the SIGTERM of a deployment.
 *   stop_timeout = 60
 *
 *   security_group = {
 *     vpc_id = var.vpc_id
 *     egress_rules = {
 *       https = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "0.0.0.0/0" }
 *     }
 *   }
 *
 *   # The module writes the two rules between the VPC link of the API and the tasks.
 *   service_discovery = {
 *     namespace_id   = module.cluster.namespace_id
 *     security_group = { id = module.api.vpc_link_security_group_id }
 *   }
 * }
 *
 * module "api" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/api-gateway/vX.Y.Z"
 *
 *   name     = "shop"
 *   vpc_link = { vpc_id = var.vpc_id, subnet_ids = var.subnet_ids }
 *
 *   integrations = {
 *     orders = {
 *       load_balancer = {
 *         listener_arn   = module.load_balancer.https_listener_arn
 *         server_name    = "orders.example.com" # the host of the rule of the service
 *         security_group = { id = module.load_balancer.security_group_id }
 *       }
 *     }
 *     portal = { service_discovery = { arn = module.portal.service_discovery_arn } }
 *   }
 *
 *   routes = {
 *     "ANY /orders/{proxy+}" = { integration = "orders", authorization = "iam" }
 *     "ANY /portal/{proxy+}" = { integration = "portal", authorization = "iam" }
 *   }
 * }
 * ```
 *
 * Without a load balancer, requests can get a 503 during a deployment: the description
 * of `service_discovery` says why, and how to lose fewer. Whoever applies
 * `service_discovery` needs permission in Cloud Map and, to write the rules, in the
 * security group of the caller, which receives one.
 *
 * `image` runs a ready image. `build` makes one from a directory with a Dockerfile
 * and sends it to a repository that goes away with the service. For that, the
 * machine that runs `terraform apply` needs Docker with Buildx and a running
 * daemon, `python3`, access to ECR and to the registries of the Dockerfile, and
 * emulation for a `RUN` of another architecture. A plan only needs permission for
 * `ecr:GetAuthorizationToken`.
 *
 * The image is built again when the Dockerfile, an argument, the architecture or
 * the content of a file changes. A new release of the base image is not a change:
 * pin its digest in the `FROM`, or change a value in `build.args` to take the
 * current release. If an image disappears from the repository, send it again with
 * the option `-replace='module.<name>.terraform_data.image[0]'`. A change of
 * `build.kms_key_arn` recreates the repository, and the description of `build`
 * says how to apply it.
 *
 * Terraform owns the deployment. Any change to the service starts one: the new
 * tasks start before the old ones stop, and if they do not stay up, the service
 * goes back to the previous revision. The apply waits for the deployment and fails
 * along with it. The next apply undoes what was changed outside Terraform, except
 * the number of tasks with `autoscaling`.
 *
 * Turning `autoscaling` on or off recreates the service, unless a `moved` block
 * next to the call of the module says that it is the same one. This one turns the
 * scaling on. To turn it off, swap the two addresses, and the service goes to
 * `desired_count`:
 *
 * ```hcl
 * moved {
 *   from = module.orders.aws_ecs_service.this[0]
 *   to   = module.orders.aws_ecs_service.autoscaled[0]
 * }
 * ```
 *
 * Whoever applies the first scaling of an ECS service in an account needs
 * permission for `iam:CreateServiceLinkedRole`. A worker can follow an SQS queue
 * with `queue` or with `queue_steps`, and the description of `autoscaling` says
 * what each one costs.
 *
 * The module grants no permission. The execution role needs the managed policy
 * `AmazonECSTaskExecutionRolePolicy`, for the image and the logs. With `secrets`,
 * it also needs `secretsmanager:GetSecretValue` or `ssm:GetParameters`, and
 * `kms:Decrypt` if a key of yours encrypts them.
 *
 * The name must be unique in the account and region, and not only in the cluster.
 * With `build`, it must also be lowercase.
 *
 * The tasks never start without a way to the image. In a public subnet, that takes
 * `assign_public_ip`, and in a private one, a NAT gateway or VPC endpoints. The
 * group that `security_group` creates only has the rules it is given: an image in
 * ECR takes port 443 to ECR and to S3, where the layers are, and the logs take
 * port 443 to CloudWatch.
 *
 * The disk of the container is read-only, except for `/tmp`, which is kept in
 * memory. ECS Exec, the only way to open a terminal in the container, needs:
 *
 * - `readonly_root_filesystem = false`, because AWS does not support it on a
 *   read-only disk.
 * - An image with a shell.
 * - A task role with `ssmmessages:CreateControlChannel`,
 *   `ssmmessages:CreateDataChannel`, `ssmmessages:OpenControlChannel` and
 *   `ssmmessages:OpenDataChannel`, on all resources.
 * - The VPC endpoint of `ssmmessages`, in a subnet without a way to the internet.
 *
 * Logs never block the application: when CloudWatch is slow, the container keeps
 * running and may lose log lines. The key in `log_kms_key_arn` must let CloudWatch
 * Logs use it.
 */

locals {
  security_group_ids = concat(var.security_group_ids, aws_security_group.this[*].id)

  target_group_arn = (
    var.load_balancer == null ? null :
    length(aws_lb_target_group.this) == 0 ? var.load_balancer.target_group_arn : aws_lb_target_group.this[0].arn
  )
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
      target_group_arn = local.target_group_arn
      container_name   = var.name
      container_port   = var.port
    }
  }

  # Only the health checks of a load balancer need it.
  health_check_grace_period_seconds = var.load_balancer == null ? null : var.load_balancer.health_check_grace_period_seconds

  dynamic "service_registries" {
    for_each = aws_service_discovery_service.this[*].arn

    content {
      registry_arn   = service_registries.value
      container_name = var.name
      container_port = var.port
    }
  }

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

  # Without the rules of the created group, the first tasks could not pull the image. And ECS refuses a
  # target group that no load balancer uses yet, which is what the listener or its rule changes.
  depends_on = [
    aws_lb_listener.this,
    aws_lb_listener_rule.this,
    aws_vpc_security_group_egress_rule.load_balancer,
    aws_vpc_security_group_egress_rule.service_discovery,
    aws_vpc_security_group_egress_rule.this,
    aws_vpc_security_group_ingress_rule.load_balancer,
    aws_vpc_security_group_ingress_rule.service_discovery,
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
      target_group_arn = local.target_group_arn
      container_name   = var.name
      container_port   = var.port
    }
  }

  health_check_grace_period_seconds = var.load_balancer == null ? null : var.load_balancer.health_check_grace_period_seconds

  dynamic "service_registries" {
    for_each = aws_service_discovery_service.this[*].arn

    content {
      registry_arn   = service_registries.value
      container_name = var.name
      container_port = var.port
    }
  }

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
    aws_lb_listener.this,
    aws_lb_listener_rule.this,
    aws_vpc_security_group_egress_rule.load_balancer,
    aws_vpc_security_group_egress_rule.service_discovery,
    aws_vpc_security_group_egress_rule.this,
    aws_vpc_security_group_ingress_rule.load_balancer,
    aws_vpc_security_group_ingress_rule.service_discovery,
    aws_vpc_security_group_ingress_rule.this,
  ]

  # The scaling owns the number of tasks after the creation.
  lifecycle {
    ignore_changes = [desired_count]
  }
}
