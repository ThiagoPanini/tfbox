# What each engine gets without being asked: port, parameter family, TLS parameter, logs, support and insights.
# What the module does not ask for comes out as "not asked".
mock_provider "aws" {
  override_during = plan
  mock_resource "aws_db_instance" {
    defaults = { engine_lifecycle_support = "not asked" }
  }
}

variables {
  name           = "orders"
  instance_class = "db.t4g.micro"
  storage        = { size = 20 }
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1" }
}

run "postgres" {
  command = plan

  variables {
    engine         = "postgres"
    engine_version = "17"
  }

  assert {
    condition     = aws_db_instance.this.identifier == "orders" && aws_db_instance.this.engine == "postgres" && aws_db_instance.this.port == 5432 && output.port == 5432 && output.engine_version == "17"
    error_message = "another identifier, engine or port"
  }

  assert {
    condition     = aws_db_parameter_group.this.family == "postgres17" && aws_db_parameter_group.this.name == "orders-postgres17" && length(aws_db_parameter_group.this.parameter) == 0
    error_message = "another parameter group: ${aws_db_parameter_group.this.name}"
  }

  assert {
    condition     = toset([for group in aws_cloudwatch_log_group.this : group.name]) == toset(["/aws/rds/instance/orders/postgresql", "/aws/rds/instance/orders/upgrade"]) && toset(aws_db_instance.this.enabled_cloudwatch_logs_exports) == toset(["postgresql", "upgrade"])
    error_message = "other logs"
  }

  assert {
    condition     = aws_db_instance.this.engine_lifecycle_support == "open-source-rds-extended-support-disabled" && aws_db_instance.this.performance_insights_enabled
    error_message = "with paid support, or without Database Insights"
  }
}

# From 15 on, PostgreSQL only takes TLS already, so the parameter is only for the versions before and for turning it off.
run "postgres_before_15_gets_the_tls_parameter" {
  command = plan

  variables {
    engine         = "postgres"
    engine_version = "14"
  }

  assert {
    condition     = one(aws_db_parameter_group.this.parameter).name == "rds.force_ssl" && one(aws_db_parameter_group.this.parameter).value == "1"
    error_message = jsonencode(aws_db_parameter_group.this.parameter)
  }
}

# Turning TLS off is left out of the real apply because of cost: `complete` sets the parameter that requires it, and
# the opposite would take another database.
run "postgres_without_tls" {
  command = plan

  variables {
    engine         = "postgres"
    engine_version = "17"
    require_tls    = false
  }

  assert {
    condition     = one(aws_db_parameter_group.this.parameter).name == "rds.force_ssl" && one(aws_db_parameter_group.this.parameter).value == "0"
    error_message = jsonencode(aws_db_parameter_group.this.parameter)
  }
}

run "mysql" {
  command = plan

  variables {
    engine         = "mysql"
    engine_version = "8.4"
  }

  assert {
    condition     = aws_db_instance.this.port == 3306 && aws_db_parameter_group.this.family == "mysql8.4" && aws_db_parameter_group.this.name == "orders-mysql8-4"
    error_message = "another port or parameter group"
  }

  assert {
    condition     = one(aws_db_parameter_group.this.parameter).name == "require_secure_transport" && one(aws_db_parameter_group.this.parameter).value == "1" && one(aws_db_parameter_group.this.parameter).apply_method == "immediate"
    error_message = jsonencode(aws_db_parameter_group.this.parameter)
  }

  assert {
    condition     = toset(aws_db_instance.this.enabled_cloudwatch_logs_exports) == toset(["error"]) && aws_db_instance.this.engine_lifecycle_support == "open-source-rds-extended-support-disabled"
    error_message = "other logs, or with paid support"
  }

  # AWS refuses Database Insights of MySQL in micro and small classes.
  assert {
    condition     = !aws_db_instance.this.performance_insights_enabled
    error_message = "Database Insights in a class that refuses it"
  }
}

run "mysql_9_only_takes_tls_already" {
  command = plan

  variables {
    engine         = "mysql"
    engine_version = "9.7"
    instance_class = "db.t4g.medium"
  }

  assert {
    condition     = length(aws_db_parameter_group.this.parameter) == 0 && aws_db_instance.this.performance_insights_enabled
    error_message = "a parameter that says the default, or no Database Insights in a class that takes it"
  }
}

# Left out of the real apply because of cost, as in postgres_without_tls.
run "mysql_9_without_tls" {
  command = plan

  variables {
    engine         = "mysql"
    engine_version = "9.7"
    require_tls    = false
  }

  assert {
    condition     = one(aws_db_parameter_group.this.parameter).name == "require_secure_transport" && one(aws_db_parameter_group.this.parameter).value == "0"
    error_message = jsonencode(aws_db_parameter_group.this.parameter)
  }
}

# MariaDB is left out of the real apply because of cost: a call has one engine, and it would take a third database.
run "mariadb" {
  command = plan

  variables {
    engine         = "mariadb"
    engine_version = "11.8"
    instance_class = "db.t4g.small"
  }

  assert {
    condition = (
      aws_db_instance.this.port == 3306 && aws_db_parameter_group.this.family == "mariadb11.8" && length(aws_db_parameter_group.this.parameter) == 0
      && toset(aws_db_instance.this.enabled_cloudwatch_logs_exports) == toset(["error"]) && !aws_db_instance.this.performance_insights_enabled
      && aws_db_instance.this.engine_lifecycle_support == "not asked"
    )
    error_message = "another default"
  }
}

run "mariadb_before_11_8_gets_the_tls_parameter" {
  command = plan

  variables {
    engine         = "mariadb"
    engine_version = "11.4"
  }

  assert {
    condition     = one(aws_db_parameter_group.this.parameter).name == "require_secure_transport" && one(aws_db_parameter_group.this.parameter).value == "1"
    error_message = jsonencode(aws_db_parameter_group.this.parameter)
  }
}

# SQL Server, Oracle and Db2 are left out of the real apply because of time: from 20 to 30 minutes to create, and Oracle
# and Db2 ask for a license or a larger class on top of it.
run "sqlserver" {
  command = plan

  variables {
    engine         = "sqlserver-se"
    engine_version = "16.00"
    instance_class = "db.m7i.large"
    license_model  = "license-included"
    locale         = { timezone = "E. South America Standard Time" }
  }

  assert {
    condition = (
      aws_db_instance.this.port == 1433 && aws_db_parameter_group.this.family == "sqlserver-se-16.0" && aws_db_parameter_group.this.name == "orders-sqlserver-se-16-0"
      && toset(aws_db_instance.this.enabled_cloudwatch_logs_exports) == toset(["error"]) && aws_db_instance.this.engine_lifecycle_support == "not asked"
      && aws_db_instance.this.license_model == "license-included" && aws_db_instance.this.timezone == "E. South America Standard Time"
    )
    error_message = "another default"
  }

  # The parameter is static in SQL Server.
  assert {
    condition     = one(aws_db_parameter_group.this.parameter).name == "rds.force_ssl" && one(aws_db_parameter_group.this.parameter).value == "1" && one(aws_db_parameter_group.this.parameter).apply_method == "pending-reboot"
    error_message = jsonencode(aws_db_parameter_group.this.parameter)
  }
}

run "oracle" {
  command = plan

  variables {
    engine         = "oracle-se2-cdb"
    engine_version = "19"
    instance_class = "db.m7i.large"
    license_model  = "license-included"
    database_name  = "ORDERS"
    locale         = { character_set = "AL32UTF8", national_character_set = "AL16UTF16" }
  }

  assert {
    condition = (
      aws_db_instance.this.port == 1521 && aws_db_parameter_group.this.family == "oracle-se2-cdb-19" && length(aws_db_parameter_group.this.parameter) == 0
      && toset(aws_db_instance.this.enabled_cloudwatch_logs_exports) == toset(["alert"]) && aws_db_instance.this.engine_lifecycle_support == "not asked"
      && aws_db_instance.this.character_set_name == "AL32UTF8" && aws_db_instance.this.nchar_character_set_name == "AL16UTF16"
    )
    error_message = "another default"
  }
}

run "db2" {
  command = plan

  variables {
    engine         = "db2-se"
    engine_version = "12.1"
    instance_class = "db.m7i.large"
    license_model  = "bring-your-own-license"
    parameters     = { "rds.ibm_customer_id" = { value = "1" }, "rds.ibm_site_id" = { value = "2" } }
  }

  assert {
    condition = (
      aws_db_instance.this.port == 50000 && aws_db_parameter_group.this.family == "db2-se-12.1" && length(aws_db_parameter_group.this.parameter) == 2
      && toset(aws_db_instance.this.enabled_cloudwatch_logs_exports) == toset(["diag.log", "notify.log"]) && aws_db_instance.this.engine_lifecycle_support == "not asked"
    )
    error_message = "another default"
  }
}

run "the_family_has_the_edition" {
  command = plan

  variables {
    engine         = "sqlserver-web"
    engine_version = "15.00"
  }

  assert {
    condition     = aws_db_parameter_group.this.family == "sqlserver-web-15.0" && aws_db_parameter_group.this.name == "orders-sqlserver-web-15-0"
    error_message = aws_db_parameter_group.this.family
  }
}
