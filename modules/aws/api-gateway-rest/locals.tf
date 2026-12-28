locals {
  # From the API and not from data sources, which wait for the apply when the call has depends_on.
  partition  = try(split(":", aws_api_gateway_rest_api.this.execution_arn)[1], null)
  account_id = try(split(":", aws_api_gateway_rest_api.this.execution_arn)[4], null)
  region     = aws_api_gateway_rest_api.this.region

  # TLS 1.2 and 1.3, forward secrecy and post-quantum keys: the pair of the policy of the load-balancer module.
  security_policy = "SecurityPolicy_TLS13_1_2_PFS_PQ_2025_09"
  closed_endpoint = !coalesce(var.execute_api_endpoint, var.domain == null)

  vpc_link_id = var.vpc_link == null ? var.vpc_link_id : aws_apigatewayv2_vpc_link.this[0].id

  # A function of this account is named by a stage variable, whose name takes no hyphen.
  stage_variable = { for key in keys(var.integrations) : key => replace(key, "-", "_") }
}
