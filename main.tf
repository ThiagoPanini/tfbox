/**
 * Creates an ECS cluster, associates capacity providers that already exist with
 * it and sets its default capacity provider strategy: where a service runs when
 * it has neither a launch type nor a strategy of its own. By default, that is
 * `FARGATE`. The module creates no service, role, network or EC2 capacity.
 *
 * With `service_discovery`, it also creates the list where the services register
 * the addresses of their tasks, a private DNS namespace of AWS Cloud Map. It is what
 * lets an HTTP API of the `api-gateway` module reach a service without a load
 * balancer. With the modules of this library, this is a cluster with the list and a
 * service registered in it:
 *
 * ```hcl
 * module "cluster" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/ecs-cluster/vX.Y.Z"
 *
 *   name              = "main"
 *   service_discovery = { name = "shop.internal", vpc_id = var.vpc_id }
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
 *
 *   # Each task is registered with this port, and ECS takes out one that fails the check.
 *   port         = 8080
 *   health_check = { command = ["CMD-SHELL", "curl -f http://localhost:8080/health || exit 1"] }
 *
 *   # Lets the tasks out to the image and to the logs.
 *   security_group = {
 *     vpc_id = var.vpc_id
 *     egress_rules = {
 *       https = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "0.0.0.0/0" }
 *     }
 *   }
 *
 *   service_discovery = { namespace_id = module.cluster.namespace_id }
 * }
 * ```
 *
 * Nothing can connect to these tasks yet. The `ecs-service` module writes the rules
 * that let a caller in, and shows an API calling a service registered in this way.
 * Whoever applies the namespace also needs permission in Route 53 and in EC2, which
 * Cloud Map calls on their behalf to create the private zone.
 *
 * The association is authoritative: the next apply removes any capacity provider
 * associated with the cluster outside the module. The outputs wait for the
 * association, so a service that uses them is only created once the cluster has
 * its default strategy.
 *
 * Container Insights is off, because AWS charges for its metrics. Set
 * `container_insights` to turn it on. According to the AWS documentation, a
 * cluster deleted without it and created again with the same name does not get it
 * at creation, unless 7 days have passed.
 *
 * The first cluster of an account requires, from whoever applies, the
 * `iam:CreateServiceLinkedRole` permission for `ecs.amazonaws.com`.
 *
 * ECS raises no error when the name already exists in the account and region: the
 * module adopts the existing cluster, and a destroy deletes it.
 */

resource "aws_ecs_cluster" "this" {
  name = var.name

  # Without this block, the default of the account applies and the plan hides changes made outside Terraform.
  setting {
    name  = "containerInsights"
    value = var.container_insights
  }

  tags = var.tags
}

# Created even when it is empty, to remove what was associated outside the module.
resource "aws_ecs_cluster_capacity_providers" "this" {
  cluster_name       = aws_ecs_cluster.this.name
  capacity_providers = var.capacity_providers

  dynamic "default_capacity_provider_strategy" {
    for_each = var.default_capacity_provider_strategy

    content {
      capacity_provider = default_capacity_provider_strategy.value.capacity_provider
      base              = default_capacity_provider_strategy.value.base
      weight            = default_capacity_provider_strategy.value.weight
    }
  }
}

# It has to be a private DNS namespace: ECS does not register its services in an HTTP one.
resource "aws_service_discovery_private_dns_namespace" "this" {
  count = var.service_discovery == null ? 0 : 1

  name = var.service_discovery.name
  vpc  = var.service_discovery.vpc_id

  tags = var.tags
}
