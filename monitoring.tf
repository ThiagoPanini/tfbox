# Before the cluster: the log groups that Aurora creates by itself never expire.
resource "aws_cloudwatch_log_group" "this" {
  for_each = toset(local.log_types)

  name              = "/aws/rds/cluster/${var.name}/${each.value}"
  retention_in_days = var.logs.retention_in_days
  kms_key_id        = var.logs.kms_key_arn
  tags              = var.tags
}

resource "aws_iam_role" "monitoring" {
  count = var.enhanced_monitoring == null ? 0 : 1

  name        = "${var.name}-monitoring"
  description = "Lets RDS write the operating system metrics of the instances of ${var.name} to CloudWatch Logs"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "monitoring.rds.amazonaws.com" }
    }]
  })
  permissions_boundary = var.enhanced_monitoring.permissions_boundary_arn
  tags                 = var.tags
}

resource "aws_iam_role_policy_attachment" "monitoring" {
  count = var.enhanced_monitoring == null ? 0 : 1

  role       = aws_iam_role.monitoring[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

resource "aws_db_event_subscription" "cluster" {
  count = var.events == null ? 0 : 1

  name             = var.name
  sns_topic        = var.events.sns_topic_arn
  source_type      = "db-cluster"
  source_ids       = [aws_rds_cluster.this.cluster_identifier]
  event_categories = var.events.cluster_categories
  tags             = var.tags
}

# Apart from the one of the cluster, because AWS takes one type of source in each subscription.
resource "aws_db_event_subscription" "instances" {
  count = var.events == null ? 0 : 1

  name             = "${var.name}-instances"
  sns_topic        = var.events.sns_topic_arn
  source_type      = "db-instance"
  source_ids       = [for instance in aws_rds_cluster_instance.this : instance.identifier]
  event_categories = var.events.instance_categories
  tags             = var.tags
}
