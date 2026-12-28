# What shows what happens in the database: logs, Database Insights, the metrics of the operating system, events and tags.
mock_provider "aws" {
  override_during = plan
}

override_resource {
  target          = aws_iam_role.monitoring[0]
  override_during = plan
  values          = { arn = "arn:aws:iam::123456789012:role/orders-monitoring" }
}

variables {
  name           = "orders"
  engine         = "postgres"
  engine_version = "17"
  instance_class = "db.t4g.micro"
  storage        = { size = 20 }
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1" }
}

run "logs_for_30_days_and_insights_for_7" {
  command = plan

  assert {
    condition     = alltrue([for group in aws_cloudwatch_log_group.this : group.retention_in_days == 30]) && toset(output.log_group_names) == toset(["/aws/rds/instance/orders/postgresql", "/aws/rds/instance/orders/upgrade"])
    error_message = "other log groups"
  }

  assert {
    condition = (
      aws_db_instance.this.performance_insights_enabled && aws_db_instance.this.database_insights_mode == "standard"
      && aws_db_instance.this.performance_insights_retention_period == 7
    )
    error_message = "other Database Insights"
  }

  # No metrics of the operating system, and no notifications.
  assert {
    condition     = aws_db_instance.this.monitoring_interval == 0 && length(aws_iam_role.monitoring) == 0 && length(aws_db_event_subscription.this) == 0
    error_message = "more than was asked"
  }
}

# A KMS key is left out of the real apply because of a security boundary: the test role creates no key.
run "the_logs_that_you_choose" {
  command = plan

  variables {
    logs = { types = ["postgresql", "iam-db-auth-error"], retention_in_days = 7, kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/1" }
  }

  assert {
    condition = (
      toset([for group in aws_cloudwatch_log_group.this : group.name]) == toset(["/aws/rds/instance/orders/postgresql", "/aws/rds/instance/orders/iam-db-auth-error"])
      && alltrue([for group in aws_cloudwatch_log_group.this : group.retention_in_days == 7 && group.kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/1"])
      && toset(aws_db_instance.this.enabled_cloudwatch_logs_exports) == toset(["postgresql", "iam-db-auth-error"])
    )
    error_message = "other logs"
  }
}

run "no_database_insights" {
  command = plan

  variables {
    database_insights = null
  }

  assert {
    condition     = !aws_db_instance.this.performance_insights_enabled
    error_message = "Database Insights without being asked"
  }
}

# The advanced mode is left out of the real apply because of cost.
run "advanced_database_insights" {
  command = plan

  variables {
    database_insights = { mode = "advanced", kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/1" }
  }

  assert {
    condition = (
      aws_db_instance.this.database_insights_mode == "advanced" && aws_db_instance.this.performance_insights_retention_period == 465
      && aws_db_instance.this.performance_insights_kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/1"
    )
    error_message = "other Database Insights"
  }
}

# Enhanced monitoring is left out of the real apply because of a security boundary: the boundary of the test roles
# does not let the role of the metrics write them, and RDS then turns them off.
run "metrics_of_the_operating_system" {
  command = plan

  variables {
    enhanced_monitoring = { permissions_boundary_arn = "arn:aws:iam::123456789012:policy/boundary" }
  }

  assert {
    condition = (
      aws_db_instance.this.monitoring_interval == 60 && aws_db_instance.this.monitoring_role_arn == "arn:aws:iam::123456789012:role/orders-monitoring"
      && aws_iam_role.monitoring[0].name == "orders-monitoring" && aws_iam_role.monitoring[0].permissions_boundary == "arn:aws:iam::123456789012:policy/boundary"
      && jsondecode(aws_iam_role.monitoring[0].assume_role_policy).Statement[0].Principal.Service == "monitoring.rds.amazonaws.com"
      && aws_iam_role_policy_attachment.monitoring[0].policy_arn == "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
      && aws_iam_role_policy_attachment.monitoring[0].role == "orders-monitoring"
    )
    error_message = "another role"
  }
}

run "events_to_a_topic" {
  command = plan

  variables {
    events = { sns_topic_arn = "arn:aws:sns:ca-central-1:123456789012:alerts" }
  }

  assert {
    condition = (
      aws_db_event_subscription.this[0].name == "orders" && aws_db_event_subscription.this[0].sns_topic == "arn:aws:sns:ca-central-1:123456789012:alerts"
      && aws_db_event_subscription.this[0].source_type == "db-instance" && toset(aws_db_event_subscription.this[0].source_ids) == toset(["orders"])
      && toset(aws_db_event_subscription.this[0].event_categories) == toset(["availability", "failover", "failure", "low storage", "maintenance", "notification", "read replica", "recovery"])
    )
    error_message = "another subscription"
  }
}

run "tags_on_everything_that_takes_them" {
  command = plan

  variables {
    engine              = "mysql"
    engine_version      = "8.4"
    options             = {}
    enhanced_monitoring = {}
    events              = { sns_topic_arn = "arn:aws:sns:ca-central-1:123456789012:alerts" }
    tags                = { team = "shop" }
  }

  assert {
    condition = alltrue([
      for tags in concat(
        [aws_db_instance.this.tags, aws_db_subnet_group.this.tags, aws_db_parameter_group.this.tags, aws_db_option_group.this[0].tags],
        [aws_security_group.this[0].tags, aws_secretsmanager_secret.this[0].tags, aws_iam_role.monitoring[0].tags, aws_db_event_subscription.this[0].tags],
        [for group in aws_cloudwatch_log_group.this : group.tags],
      ) : tags == tomap({ team = "shop" })
    ])
    error_message = "a resource without the tags"
  }
}
