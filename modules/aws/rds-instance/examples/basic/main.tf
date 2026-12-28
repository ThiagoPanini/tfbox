# A PostgreSQL database with the password of the module and one connection string. It keeps the protection
# against deletion and the final snapshot.
module "database" {
  source = "../../"

  name           = "${var.name_prefix}basic"
  engine         = "postgres"
  engine_version = "17"
  instance_class = "db.t4g.micro"
  storage        = { size = 20 }
  database_name  = "orders"
  subnet_ids     = data.aws_subnets.default.ids
  security_group = { vpc_id = data.aws_vpc.default.id }

  connection_strings = { api = "postgresql://{username}:{password}@{host}:{port}/{database}" }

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
