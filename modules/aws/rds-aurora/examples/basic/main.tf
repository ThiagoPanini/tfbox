# An Aurora PostgreSQL cluster of one db.serverless instance that pauses when nobody uses it, with the password of
# the module, two connection strings, one to write and one to read, and every log of its engine. It keeps the
# protection against deletion, which covers the instance too, and the final snapshot.
module "database" {
  source = "../../"

  name   = "${var.name_prefix}basic"
  engine = "aurora-postgresql"
  # 16 and not 17 in the first apply, so that the TLS parameter, which 17 already has, also goes to AWS.
  engine_version = "16"
  capacity       = { min = 0, max = 1, pause_after = 600 }
  database_name  = "orders"
  subnet_ids     = data.aws_subnets.default.ids
  security_group = { vpc_id = data.aws_vpc.default.id }

  # Raising it changes the password, and a new cluster takes any number.
  password = { version = 2 }

  connection_strings = {
    api     = "postgresql://{username}:{password}@{host}:{port}/{database}"
    reports = "postgresql://{username}:{password}@{reader_host}:{port}/{database}"
  }

  logs = { types = ["postgresql", "instance", "iam-db-auth-error"] }

  # The test role only creates a security group with this tag.
  tags = { Name = "${var.name_prefix}basic" }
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
