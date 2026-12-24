/**
 * Creates an ECS cluster, associates capacity providers that already exist with
 * it and sets its default capacity provider strategy: where a service runs when
 * it has neither a launch type nor a strategy of its own. By default, that is
 * `FARGATE`. The module creates no service, role, network or EC2 capacity.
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
