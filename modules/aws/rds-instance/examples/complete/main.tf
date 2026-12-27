# A MySQL database with what a call can turn on: the password kept by RDS, a user and a port of its own,
# parameters, options, logs, metrics, events, IAM logins, the way of upgrading and who connects to it.
module "database" {
  source = "../../"

  name           = "${var.name_prefix}complete"
  engine         = "mysql"
  engine_version = "8.4"
  instance_class = "db.t4g.micro"
  storage        = { size = 20, max_size = 100 }
  database_name  = "orders"
  username       = "ordersadmin"
  port           = 3307
  ca_certificate = "rds-ca-rsa4096-g1"
  subnet_ids     = data.aws_subnets.default.ids

  security_group = {
    vpc_id                    = data.aws_vpc.default.id
    client_security_group_ids = { api = aws_security_group.api.id }
    client_cidr_ipv4          = { office = "10.0.0.0/16" }
  }
  security_group_ids = [aws_security_group.existing.id]

  password           = { managed_by_rds = true }
  iam_authentication = true
  parameters         = { slow_query_log = { value = "1" }, log_output = { value = "FILE" } }
  options            = { MARIADB_AUDIT_PLUGIN = { settings = { SERVER_AUDIT_EVENTS = "CONNECT" } } }

  logs                = { types = ["audit", "error", "slowquery"], retention_in_days = 7 }
  backup              = { retention_in_days = 1, window = "04:00-04:30" }
  maintenance_window  = "sun:05:00-sun:05:30"
  enhanced_monitoring = { permissions_boundary_arn = var.permissions_boundary_arn }
  events              = { sns_topic_arn = aws_sns_topic.alerts.arn }
  extended_support    = true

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
