# Two services that call each other through Cloud Map: each one lets in the group of the other.
module "orders" {
  source = "../../"

  name               = "orders"
  cluster_arn        = "arn:aws:ecs:ca-central-1:123456789012:cluster/main"
  subnet_ids         = ["subnet-a", "subnet-b"]
  execution_role_arn = "arn:aws:iam::123456789012:role/orders-execution"
  image              = "public.ecr.aws/docker/library/busybox:1.37"
  port               = 8080
  health_check       = { command = ["CMD", "/server", "health"] }
  security_group     = { vpc_id = "vpc-main", egress_rules = {} }

  service_discovery = {
    namespace_id   = "ns-e4anhexample0004"
    security_group = { id = module.billing.security_group_id }
  }
}

module "billing" {
  source = "../../"

  name               = "billing"
  cluster_arn        = "arn:aws:ecs:ca-central-1:123456789012:cluster/main"
  subnet_ids         = ["subnet-a", "subnet-b"]
  execution_role_arn = "arn:aws:iam::123456789012:role/billing-execution"
  image              = "public.ecr.aws/docker/library/busybox:1.37"
  port               = 8080
  health_check       = { command = ["CMD", "/server", "health"] }
  security_group     = { vpc_id = "vpc-main", egress_rules = {} }

  service_discovery = {
    namespace_id   = "ns-e4anhexample0004"
    security_group = { id = module.orders.security_group_id }
  }
}
