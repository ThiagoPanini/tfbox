# The parameters and what else of the engine a call chooses.
mock_provider "aws" {
  override_during = plan
}

variables {
  name           = "orders"
  engine         = "aurora-mysql"
  engine_version = "8.4"
  capacity       = { min = 2, max = 4 }
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1" }
}

run "parameters_of_the_engine" {
  command = plan

  variables {
    require_tls = false
    parameters  = { server_audit_logging = { value = "1" }, performance_schema = { value = "1", apply_method = "pending-reboot" } }
  }

  assert {
    condition = (
      toset([for parameter in aws_rds_cluster_parameter_group.this.parameter : "${parameter.name}=${parameter.value},${parameter.apply_method}"])
      == toset(["require_secure_transport=OFF,immediate", "server_audit_logging=1,immediate", "performance_schema=1,pending-reboot"])
    )
    error_message = jsonencode(aws_rds_cluster_parameter_group.this.parameter)
  }
}

# What the call writes wins over the TLS parameter of the module.
run "a_parameter_of_tls_of_yours" {
  command = plan

  variables {
    require_tls = false
    parameters  = { require_secure_transport = { value = "ON" } }
  }

  assert {
    condition     = one(aws_rds_cluster_parameter_group.this.parameter).value == "ON"
    error_message = jsonencode(aws_rds_cluster_parameter_group.this.parameter)
  }
}

run "nothing_on_without_being_asked" {
  command = plan

  assert {
    condition = (
      !aws_rds_cluster.this.enable_http_endpoint && aws_rds_cluster.this.backtrack_window == 0
      && length(aws_rds_cluster_role_association.this) == 0 && !aws_rds_cluster.this.iam_database_authentication_enabled
    )
    error_message = "more than was asked"
  }
}

run "sql_over_https_and_backtrack" {
  command = plan

  variables {
    data_api        = true
    backtrack_hours = 24
  }

  assert {
    condition     = aws_rds_cluster.this.enable_http_endpoint && aws_rds_cluster.this.backtrack_window == 86400
    error_message = "no Data API, or another window: ${aws_rds_cluster.this.backtrack_window}"
  }
}

# Feature roles are left out of the real apply because of a security boundary: the test role passes no role to RDS.
run "roles_for_features_of_postgresql" {
  command = plan

  variables {
    engine            = "aurora-postgresql"
    engine_version    = "17"
    feature_role_arns = { s3Import = "arn:aws:iam::123456789012:role/import", Lambda = "arn:aws:iam::123456789012:role/invoke" }
  }

  assert {
    condition = (
      toset(keys(aws_rds_cluster_role_association.this)) == toset(["s3Import", "Lambda"])
      && aws_rds_cluster_role_association.this["s3Import"].feature_name == "s3Import" && aws_rds_cluster_role_association.this["s3Import"].role_arn == "arn:aws:iam::123456789012:role/import"
      && aws_rds_cluster_role_association.this["s3Import"].db_cluster_identifier == "orders"
    )
    error_message = "other associations"
  }
}

# Left out of the real apply for the same reason.
run "roles_of_mysql_have_no_feature_name" {
  command = plan

  variables {
    feature_role_arns = { s3 = "arn:aws:iam::123456789012:role/import" }
    parameters        = { aws_default_s3_role = { value = "arn:aws:iam::123456789012:role/import" } }
  }

  assert {
    condition     = aws_rds_cluster_role_association.this["s3"].feature_name == null && aws_rds_cluster_role_association.this["s3"].role_arn == "arn:aws:iam::123456789012:role/import"
    error_message = "another association"
  }
}
