# Who reaches the database: the subnet group, the security group and its rules.
mock_provider "aws" {
  override_during = plan
}

override_resource {
  target          = aws_security_group.this[0]
  override_during = plan
  values          = { id = "sg-database" }
}

variables {
  name           = "orders"
  engine         = "aurora-postgresql"
  engine_version = "17"
  capacity       = { min = 0.5, max = 4 }
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = {
    vpc_id                    = "vpc-1"
    client_security_group_ids = { api = "sg-api", web = "sg-web" }
    client_cidr_ipv4          = { office = "10.20.0.0/16" }
  }
  tags = { Name = "orders", team = "shop" }
}

run "a_private_database_of_its_own_group" {
  command = plan

  assert {
    condition = (
      !aws_rds_cluster_instance.this["1"].publicly_accessible && aws_rds_cluster.this.db_subnet_group_name == "orders"
      && aws_db_subnet_group.this.name == "orders" && toset(aws_db_subnet_group.this.subnet_ids) == toset(["subnet-1", "subnet-2"])
      && toset(aws_rds_cluster.this.vpc_security_group_ids) == toset(["sg-database"])
    )
    error_message = "public, or in other subnets or groups"
  }

  # Not only the name, which the service that uses the database often has too.
  assert {
    condition = (
      aws_security_group.this[0].name == "orders-rds" && aws_security_group.this[0].vpc_id == "vpc-1"
      && aws_security_group.this[0].tags == tomap({ Name = "orders", team = "shop" }) && output.security_group_id == "sg-database"
    )
    error_message = "another security group"
  }

  # Both sides of each client group, only on the port of the database.
  assert {
    condition = alltrue([
      for client, group in { api = "sg-api", web = "sg-web" } : (
        aws_vpc_security_group_ingress_rule.client_group[client].security_group_id == "sg-database"
        && aws_vpc_security_group_ingress_rule.client_group[client].referenced_security_group_id == group
        && aws_vpc_security_group_ingress_rule.client_group[client].ip_protocol == "tcp"
        && aws_vpc_security_group_ingress_rule.client_group[client].from_port == 5432 && aws_vpc_security_group_ingress_rule.client_group[client].to_port == 5432
        && aws_vpc_security_group_egress_rule.client_group[client].security_group_id == group
        && aws_vpc_security_group_egress_rule.client_group[client].referenced_security_group_id == "sg-database"
        && aws_vpc_security_group_egress_rule.client_group[client].from_port == 5432 && aws_vpc_security_group_egress_rule.client_group[client].to_port == 5432
      )
    ])
    error_message = "a rule is missing, or opens something else"
  }

  # A range only comes in.
  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.client_range["office"].cidr_ipv4 == "10.20.0.0/16" && aws_vpc_security_group_ingress_rule.client_range["office"].from_port == 5432
      && aws_vpc_security_group_ingress_rule.client_range["office"].to_port == 5432 && toset(keys(aws_vpc_security_group_egress_rule.client_group)) == toset(["api", "web"])
    )
    error_message = "another rule for the range"
  }

  # The rules have no tags: the test role refuses a tag in an outbound rule.
  assert {
    condition = alltrue(concat(
      [for rule in aws_vpc_security_group_ingress_rule.client_group : rule.tags == null],
      [for rule in aws_vpc_security_group_egress_rule.client_group : rule.tags == null],
      [for rule in aws_vpc_security_group_ingress_rule.client_range : rule.tags == null],
    ))
    error_message = "a rule with tags"
  }
}

run "a_group_without_clients_lets_nobody_in" {
  command = plan

  variables {
    security_group = { vpc_id = "vpc-1" }
  }

  assert {
    condition = (
      aws_security_group.this[0].name == "orders-rds" && length(aws_security_group.this[0].ingress) == 0
      && length(aws_vpc_security_group_ingress_rule.client_group) == 0 && length(aws_vpc_security_group_ingress_rule.client_range) == 0
      && length(aws_vpc_security_group_egress_rule.client_group) == 0
    )
    error_message = "a rule without a client"
  }
}

run "the_rules_follow_the_port" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4"
    port           = 3307
  }

  assert {
    condition = (
      aws_rds_cluster.this.port == 3307 && output.port == 3307 && aws_vpc_security_group_ingress_rule.client_group["api"].from_port == 3307
      && aws_vpc_security_group_egress_rule.client_group["api"].to_port == 3307 && aws_vpc_security_group_ingress_rule.client_range["office"].from_port == 3307
    )
    error_message = "a rule on another port"
  }
}

run "groups_that_already_exist_come_along" {
  command = plan

  variables {
    security_group_ids = ["sg-1"]
  }

  assert {
    condition     = toset(aws_rds_cluster.this.vpc_security_group_ids) == toset(["sg-1", "sg-database"])
    error_message = "another set of groups"
  }
}

run "only_groups_that_already_exist" {
  command = plan

  variables {
    security_group     = null
    security_group_ids = ["sg-1"]
  }

  assert {
    condition     = toset(aws_rds_cluster.this.vpc_security_group_ids) == toset(["sg-1"]) && length(aws_security_group.this) == 0 && output.security_group_id == null
    error_message = "a group of the module without being asked"
  }
}
