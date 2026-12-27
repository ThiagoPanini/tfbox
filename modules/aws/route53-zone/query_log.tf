# Route 53 only writes to a log group of us-east-1, whatever the region of whoever applies.
resource "aws_cloudwatch_log_group" "queries" {
  count = var.query_log == null ? 0 : 1

  region = "us-east-1"
  # The name that AWS itself gives it.
  name              = "/aws/route53/${var.name}"
  retention_in_days = var.query_log.retention_in_days
  kms_key_id        = var.query_log.kms_key_arn

  tags = var.tags
}

# Attached to the log group, and not a policy of the account, of which AWS takes only 10 in a
# region. It names the account and not the zone: to name the zone, it would have to wait for it,
# and the log would then be turned on before AWS knows of the permission.
resource "aws_cloudwatch_log_resource_policy" "queries" {
  count = var.query_log == null ? 0 : 1

  region       = "us-east-1"
  resource_arn = aws_cloudwatch_log_group.queries[0].arn

  policy_document = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "route53.amazonaws.com" }
      Action    = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource  = "${aws_cloudwatch_log_group.queries[0].arn}:*"
      # The account of the log group comes from its ARN, and not from a data source, which
      # Terraform puts off to the apply in a call with depends_on.
      Condition = { StringEquals = { "aws:SourceAccount" = split(":", aws_cloudwatch_log_group.queries[0].arn)[4] } }
    }]
  })
}

resource "aws_route53_query_log" "this" {
  count = var.query_log == null ? 0 : 1

  zone_id                  = aws_route53_zone.this.zone_id
  cloudwatch_log_group_arn = aws_cloudwatch_log_group.queries[0].arn

  # AWS refuses the log while it does not know of the permission, and the provider asks only once.
  depends_on = [aws_cloudwatch_log_resource_policy.queries]
}
