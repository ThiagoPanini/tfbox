locals {
  flow_log_in_cloudwatch = var.flow_log == null ? false : var.flow_log.s3 == null

  # The log group and the role have a name of their own, and take no Name tag.
  tags_without_name = { for key, value in var.tags : key => value if key != "Name" }
}

# AWS creates it again for almost any change, and what is already recorded stays where it is.
resource "aws_flow_log" "this" {
  count = var.flow_log == null ? 0 : 1

  vpc_id               = aws_vpc.this.id
  traffic_type         = var.flow_log.traffic_type
  log_destination_type = local.flow_log_in_cloudwatch ? "cloud-watch-logs" : "s3"
  log_destination = (local.flow_log_in_cloudwatch ? aws_cloudwatch_log_group.flow_log[0].arn :
  join("/", compact([var.flow_log.s3.bucket_arn, var.flow_log.s3.prefix])))
  iam_role_arn = one(aws_iam_role.flow_log[*].arn)

  tags = merge(var.tags, { Name = var.name })

  # AWS accepts a flow log whose role cannot write yet, and only says so in its status.
  depends_on = [aws_iam_role_policy.flow_log]
}

resource "aws_cloudwatch_log_group" "flow_log" {
  count = local.flow_log_in_cloudwatch ? 1 : 0

  name              = "/aws/vpc/${var.name}"
  retention_in_days = coalesce(var.flow_log.retention_in_days, 30)
  kms_key_id        = var.flow_log.kms_key_arn

  tags = local.tags_without_name
}

resource "aws_iam_role" "flow_log" {
  count = local.flow_log_in_cloudwatch ? 1 : 0

  name                 = "${var.name}-flow-log"
  description          = "Writes the flow log of the VPC of the same name"
  permissions_boundary = var.flow_log.permissions_boundary_arn

  # Only for the flow logs of this account and region.
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "vpc-flow-logs.amazonaws.com" }
      Condition = {
        StringEquals = { "aws:SourceAccount" = aws_vpc.this.owner_id }
        ArnLike      = { "aws:SourceArn" = replace(aws_vpc.this.arn, "/vpc/.*$/", "vpc-flow-log/*") }
      }
    }]
  })

  tags = local.tags_without_name
}

resource "aws_iam_role_policy" "flow_log" {
  count = local.flow_log_in_cloudwatch ? 1 : 0

  name = "${var.name}-flow-log"
  role = aws_iam_role.flow_log[0].id

  # Without logs:CreateLogGroup: a flow log that outlives its log group would create one that never expires.
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.flow_log[0].arn}:*"
      },
      {
        Effect   = "Allow"
        Action   = ["logs:DescribeLogGroups", "logs:DescribeLogStreams"]
        Resource = "*"
      },
    ]
  })
}
