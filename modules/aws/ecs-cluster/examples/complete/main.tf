module "cluster" {
  source = "../../"

  name = "${var.name_prefix}complete"

  container_insights = "enhanced"

  capacity_providers = ["FARGATE", "FARGATE_SPOT"]

  default_capacity_provider_strategy = [
    { capacity_provider = "FARGATE", base = 1, weight = 1 },
    { capacity_provider = "FARGATE_SPOT", weight = 3 },
  ]

  tags = {
    example = "complete"
  }
}
