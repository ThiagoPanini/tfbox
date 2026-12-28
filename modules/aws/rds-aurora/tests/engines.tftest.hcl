# What each engine gets without being asked: port, parameter family, TLS parameter, logs and support.
mock_provider "aws" {
  override_during = plan
}

variables {
  name           = "orders"
  engine         = "aurora-postgresql"
  engine_version = "17"
  capacity       = { min = 2, max = 4 }
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1" }
}

run "postgresql" {
  command = plan

  assert {
    condition = (
      aws_rds_cluster.this.cluster_identifier == "orders" && aws_rds_cluster.this.engine == "aurora-postgresql" && aws_rds_cluster.this.port == 5432
      && output.port == 5432 && output.engine == "aurora-postgresql" && output.engine_version == "17" && aws_rds_cluster.this.engine_version == "17"
    )
    error_message = "another identifier, engine or port"
  }

  # From 17 on, PostgreSQL only takes TLS already: a parameter that says the default would differ in every plan.
  assert {
    condition = (
      aws_rds_cluster_parameter_group.this.family == "aurora-postgresql17" && aws_rds_cluster_parameter_group.this.name == "orders-aurora-postgresql17"
      && length(aws_rds_cluster_parameter_group.this.parameter) == 0 && aws_rds_cluster.this.db_cluster_parameter_group_name == "orders-aurora-postgresql17"
    )
    error_message = "another parameter group: ${aws_rds_cluster_parameter_group.this.name}"
  }

  assert {
    condition = (
      toset([for group in aws_cloudwatch_log_group.this : group.name]) == toset(["/aws/rds/cluster/orders/postgresql"])
      && toset(aws_rds_cluster.this.enabled_cloudwatch_logs_exports) == toset(["postgresql"])
    )
    error_message = "other logs"
  }

  assert {
    condition     = aws_rds_cluster.this.engine_lifecycle_support == "open-source-rds-extended-support-disabled"
    error_message = "with paid support"
  }
}

run "postgresql_before_17_gets_the_tls_parameter" {
  command = plan

  variables {
    engine_version = "16"
  }

  assert {
    condition = (
      one(aws_rds_cluster_parameter_group.this.parameter).name == "rds.force_ssl" && one(aws_rds_cluster_parameter_group.this.parameter).value == "1"
      && one(aws_rds_cluster_parameter_group.this.parameter).apply_method == "immediate" && aws_rds_cluster_parameter_group.this.name == "orders-aurora-postgresql16"
    )
    error_message = jsonencode(aws_rds_cluster_parameter_group.this.parameter)
  }
}

# Left out of the real apply because of cost: a call has one version, and `complete`, which turns TLS off, runs MySQL.
run "postgresql_without_tls" {
  command = plan

  variables {
    require_tls = false
  }

  assert {
    condition     = one(aws_rds_cluster_parameter_group.this.parameter).name == "rds.force_ssl" && one(aws_rds_cluster_parameter_group.this.parameter).value == "0"
    error_message = jsonencode(aws_rds_cluster_parameter_group.this.parameter)
  }
}

run "postgresql_before_17_without_tls_is_the_default_of_aws" {
  command = plan

  variables {
    engine_version = "16"
    require_tls    = false
  }

  assert {
    condition     = length(aws_rds_cluster_parameter_group.this.parameter) == 0
    error_message = jsonencode(aws_rds_cluster_parameter_group.this.parameter)
  }
}

# The whole version is accepted as it is, to be born in it, and the major version comes from it.
run "postgresql_with_the_whole_version" {
  command = plan

  variables {
    engine_version = "16.8"
  }

  assert {
    condition     = aws_rds_cluster.this.engine_version == "16.8" && output.engine_version == "16" && aws_rds_cluster_parameter_group.this.family == "aurora-postgresql16"
    error_message = "another version"
  }
}

run "mysql" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4"
  }

  assert {
    condition = (
      aws_rds_cluster.this.port == 3306 && output.engine_version == "8.4"
      && aws_rds_cluster_parameter_group.this.family == "aurora-mysql8.4" && aws_rds_cluster_parameter_group.this.name == "orders-aurora-mysql8-4"
      && length(aws_rds_cluster_parameter_group.this.parameter) == 0
    )
    error_message = "another port or parameter group"
  }

  assert {
    condition = (
      toset([for group in aws_cloudwatch_log_group.this : group.name]) == toset(["/aws/rds/cluster/orders/error"])
      && toset(aws_rds_cluster.this.enabled_cloudwatch_logs_exports) == toset(["error"])
      && aws_rds_cluster.this.engine_lifecycle_support == "open-source-rds-extended-support-disabled"
    )
    error_message = "other logs, or with paid support"
  }
}

run "mysql_without_tls" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4"
    require_tls    = false
  }

  assert {
    condition     = one(aws_rds_cluster_parameter_group.this.parameter).name == "require_secure_transport" && one(aws_rds_cluster_parameter_group.this.parameter).value == "OFF"
    error_message = jsonencode(aws_rds_cluster_parameter_group.this.parameter)
  }
}

# MySQL 8.0 is left out of the real apply because of cost: a call has one version, and it would take a third database.
run "mysql_8_0_gets_the_tls_parameter" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.0.mysql_aurora.3.14.0"
  }

  assert {
    condition = (
      aws_rds_cluster_parameter_group.this.family == "aurora-mysql8.0" && output.engine_version == "8.0"
      && one(aws_rds_cluster_parameter_group.this.parameter).name == "require_secure_transport" && one(aws_rds_cluster_parameter_group.this.parameter).value == "ON"
    )
    error_message = jsonencode(aws_rds_cluster_parameter_group.this.parameter)
  }
}

run "mysql_8_0_without_tls_is_the_default_of_aws" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.0"
    require_tls    = false
  }

  assert {
    condition     = length(aws_rds_cluster_parameter_group.this.parameter) == 0
    error_message = jsonencode(aws_rds_cluster_parameter_group.this.parameter)
  }
}
