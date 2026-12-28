# An Aurora MySQL cluster with what a call can turn on: two instances, one of a fixed class and one db.serverless,
# the password kept by RDS, a user and a port of its own, parameters with audit, logs, events, IAM logins, SQL over
# HTTPS, Backtrack, I/O-Optimized, Extended Support, the way of upgrading and who connects to it.
module "database" {
  source = "../../"

  name           = "${var.name_prefix}complete"
  engine         = "aurora-mysql"
  engine_version = "8.4"
  capacity       = { min = 2, max = 4 }
  database_name  = "orders"
  username       = "ordersadmin"
  port           = 3307
  ca_certificate = "rds-ca-rsa4096-g1"
  subnet_ids     = data.aws_subnets.default.ids

  # A fixed class that takes SQL over HTTPS, which no t class does.
  instance_class = "db.r6g.large"

  instances = {
    "1" = {}
    # Scales on its own, in the zone of one of the subnets.
    "2" = {
      instance_class     = "db.serverless"
      promotion_tier     = 2
      availability_zone  = data.aws_subnet.first.availability_zone
      maintenance_window = "mon:05:00-mon:05:30"
    }
  }

  security_group = {
    vpc_id                    = data.aws_vpc.default.id
    client_security_group_ids = { api = aws_security_group.api.id }
    client_cidr_ipv4          = { office = "10.0.0.0/16" }
  }
  security_group_ids = [aws_security_group.existing.id]

  password           = { managed_by_rds = true }
  iam_authentication = true
  # Off in the first apply only: from 8.4 on, AWS already requires TLS, and only the opposite goes to AWS.
  require_tls = false
  data_api    = true

  backtrack_hours = 1
  io_optimized    = true
  parameters = {
    server_audit_logging = { value = "1" }
    server_audit_events  = { value = "CONNECT" }
    slow_query_log       = { value = "1" }
    general_log          = { value = "1", apply_method = "pending-reboot" }
  }

  logs               = { types = ["audit", "error", "general", "slowquery", "instance", "iam-db-auth-error"], retention_in_days = 7 }
  backup             = { retention_in_days = 1, window = "04:00-04:30" }
  maintenance_window = "sun:05:00-sun:05:30"
  extended_support   = true

  events = {
    sns_topic_arn       = aws_sns_topic.alerts.arn
    cluster_categories  = ["configuration change", "failover", "failure", "maintenance", "notification"]
    instance_categories = ["availability", "failure", "low storage", "maintenance", "notification", "recovery"]
  }

  apply_immediately          = true
  auto_minor_version_upgrade = false

  # Only because nothing in this database is worth keeping.
  deletion_protection = false
  final_snapshot      = false

  # The test role only creates a security group with this tag.
  tags = { Name = "${var.name_prefix}complete" }
}

# trivy:ignore:AWS-0095 -- RDS cannot use the key that AWS manages for SNS, and a key of ours would have to exist beforehand
resource "aws_sns_topic" "alerts" {
  name = "${var.name_prefix}complete"
}

# Stands for the security group of the application that connects.
resource "aws_security_group" "api" {
  name        = "${var.name_prefix}complete-api"
  description = "Clients of the database"
  vpc_id      = data.aws_vpc.default.id
  tags        = { Name = "${var.name_prefix}complete-api" }
}

# Stands for a group that the account already has, added along with the one of the module.
resource "aws_security_group" "existing" {
  name        = "${var.name_prefix}complete-existing"
  description = "Added to the database"
  vpc_id      = data.aws_vpc.default.id
  tags        = { Name = "${var.name_prefix}complete-existing" }
}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# Always the same one: another zone in the next plan would ask to move the instance, which the module refuses.
data "aws_subnet" "first" {
  id = sort(data.aws_subnets.default.ids)[0]
}
