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
  engine         = "aurora-postgresql"
  engine_version = "17"
  capacity       = { min = 2, max = 4 }
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1" }
}

run "logs_for_30_days_and_insights_for_7" {
  command = plan

  assert {
    condition = (
      alltrue([for group in aws_cloudwatch_log_group.this : group.retention_in_days == 30])
      && toset(output.log_group_names) == toset(["/aws/rds/cluster/orders/postgresql"])
    )
    error_message = "other log groups"
  }

  assert {
    condition = (
      aws_rds_cluster.this.performance_insights_enabled && aws_rds_cluster.this.database_insights_mode == "standard"
      && aws_rds_cluster.this.performance_insights_retention_period == 7
    )
    error_message = "other Database Insights"
  }

  # No metrics of the operating system, and no notifications.
  assert {
    condition = (
      aws_rds_cluster_instance.this["1"].monitoring_interval == 0 && length(aws_iam_role.monitoring) == 0
      && length(aws_db_event_subscription.cluster) == 0 && length(aws_db_event_subscription.instances) == 0
    )
    error_message = "more than was asked"
  }
}

# A KMS key is left out of the real apply because of a security boundary: the test role creates no key.
run "the_logs_that_you_choose" {
  command = plan

  variables {
    logs = { types = ["postgresql", "iam-db-auth-error", "instance"], retention_in_days = 7, kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/1" }
  }

  assert {
    condition = (
      toset([for group in aws_cloudwatch_log_group.this : group.name]) == toset(["/aws/rds/cluster/orders/postgresql", "/aws/rds/cluster/orders/iam-db-auth-error", "/aws/rds/cluster/orders/instance"])
      && alltrue([for group in aws_cloudwatch_log_group.this : group.retention_in_days == 7 && group.kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/1"])
      && toset(aws_rds_cluster.this.enabled_cloudwatch_logs_exports) == toset(["postgresql", "iam-db-auth-error", "instance"])
    )
    error_message = "other logs"
  }
}

# Collecting holds a serverless instance above its minimum, so below 2 ACUs the module leaves it off.
run "no_insights_below_2_acus" {
  command = plan

  variables {
    capacity = { min = 1.5, max = 4 }
  }

  assert {
    condition     = !aws_rds_cluster.this.performance_insights_enabled && aws_rds_cluster.this.database_insights_mode == "standard"
    error_message = "Database Insights that holds the capacity up"
  }
}

run "no_insights_with_a_pause" {
  command = plan

  variables {
    capacity = { min = 0, max = 4 }
  }

  assert {
    condition     = !aws_rds_cluster.this.performance_insights_enabled
    error_message = "Database Insights that holds the capacity up"
  }
}

# The minimum only counts for serverless instances.
run "insights_in_a_fixed_class" {
  command = plan

  variables {
    instance_class = "db.r6g.large"
    capacity       = { min = 0.5, max = 4 }
  }

  assert {
    condition     = aws_rds_cluster.this.performance_insights_enabled
    error_message = "no Database Insights without a serverless instance"
  }
}

run "no_insights_when_one_instance_of_many_is_serverless" {
  command = plan

  variables {
    capacity  = { min = 1, max = 4 }
    instances = { "1" = { instance_class = "db.r6g.large", availability_zone = "ca-central-1a" }, "2" = { availability_zone = "ca-central-1b" } }
  }

  assert {
    condition     = !aws_rds_cluster.this.performance_insights_enabled
    error_message = "Database Insights that holds the capacity up"
  }
}

# The mode that you write applies, even where the module would leave it off.
run "insights_that_you_ask_for" {
  command = plan

  variables {
    capacity          = { min = 0.5, max = 4 }
    database_insights = { mode = "standard" }
  }

  assert {
    condition     = aws_rds_cluster.this.performance_insights_enabled && aws_rds_cluster.this.performance_insights_retention_period == 7
    error_message = "the mode that was written did not apply"
  }
}

# AWS refuses Database Insights of MySQL in t3, micro and small classes.
run "no_insights_of_mysql_in_a_t3_class" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4"
    instance_class = "db.t3.medium"
  }

  assert {
    condition     = !aws_rds_cluster.this.performance_insights_enabled
    error_message = "Database Insights in a class that refuses it"
  }
}

run "no_insights_of_mysql_in_a_small_class" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4"
    instances      = { "1" = { availability_zone = "ca-central-1a" }, "2" = { instance_class = "db.t4g.small", availability_zone = "ca-central-1b" } }
  }

  assert {
    condition     = !aws_rds_cluster.this.performance_insights_enabled
    error_message = "Database Insights in a class that refuses it"
  }
}

run "no_insights_of_mysql_in_a_micro_class" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4"
    instance_class = "db.t4g.micro"
  }

  assert {
    condition     = !aws_rds_cluster.this.performance_insights_enabled
    error_message = "Database Insights in a class that refuses it"
  }
}

run "insights_of_mysql_in_a_medium_class" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4"
    instance_class = "db.t4g.medium"
  }

  assert {
    condition     = aws_rds_cluster.this.performance_insights_enabled
    error_message = "no Database Insights in a class that takes it"
  }
}

run "insights_of_postgresql_in_a_t3_class" {
  command = plan

  variables {
    instance_class = "db.t3.medium"
  }

  assert {
    condition     = aws_rds_cluster.this.performance_insights_enabled
    error_message = "no Database Insights in PostgreSQL"
  }
}

run "no_database_insights" {
  command = plan

  variables {
    database_insights = null
  }

  assert {
    condition     = !aws_rds_cluster.this.performance_insights_enabled && aws_rds_cluster.this.database_insights_mode == "standard"
    error_message = "Database Insights without being asked"
  }
}

# The advanced mode is left out of the real apply because of cost. A KMS key, because of a security boundary.
run "advanced_database_insights" {
  command = plan

  variables {
    database_insights = { mode = "advanced", kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/1" }
  }

  assert {
    condition = (
      aws_rds_cluster.this.database_insights_mode == "advanced" && aws_rds_cluster.this.performance_insights_retention_period == 465
      && aws_rds_cluster.this.performance_insights_kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/1"
    )
    error_message = "other Database Insights"
  }
}

# Enhanced monitoring is left out of the real apply because of a security boundary: the test role passes no role to RDS.
run "metrics_of_the_operating_system_of_every_instance" {
  command = plan

  variables {
    enhanced_monitoring = { interval = 15, permissions_boundary_arn = "arn:aws:iam::123456789012:policy/boundary" }
    instances           = { "1" = { availability_zone = "ca-central-1a" }, "2" = { availability_zone = "ca-central-1b" } }
  }

  assert {
    condition = alltrue([
      for instance in aws_rds_cluster_instance.this : instance.monitoring_interval == 15 && instance.monitoring_role_arn == "arn:aws:iam::123456789012:role/orders-monitoring"
    ])
    error_message = "an instance without metrics"
  }

  # Only in the instances: written in the cluster too, the instances would differ in every plan.
  assert {
    condition = (
      aws_iam_role.monitoring[0].name == "orders-monitoring" && aws_iam_role.monitoring[0].permissions_boundary == "arn:aws:iam::123456789012:policy/boundary"
      && jsondecode(aws_iam_role.monitoring[0].assume_role_policy).Statement[0].Principal.Service == "monitoring.rds.amazonaws.com"
      && aws_iam_role_policy_attachment.monitoring[0].policy_arn == "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
      && aws_iam_role_policy_attachment.monitoring[0].role == "orders-monitoring"
    )
    error_message = "another role"
  }
}

run "events_of_the_cluster_and_of_the_instances" {
  command = plan

  variables {
    events    = { sns_topic_arn = "arn:aws:sns:ca-central-1:123456789012:alerts" }
    instances = { "1" = { availability_zone = "ca-central-1a" }, "2" = { availability_zone = "ca-central-1b" } }
  }

  assert {
    condition = (
      aws_db_event_subscription.cluster[0].name == "orders" && aws_db_event_subscription.cluster[0].sns_topic == "arn:aws:sns:ca-central-1:123456789012:alerts"
      && aws_db_event_subscription.cluster[0].source_type == "db-cluster" && toset(aws_db_event_subscription.cluster[0].source_ids) == toset(["orders"])
      && toset(aws_db_event_subscription.cluster[0].event_categories) == toset(["failover", "failure", "maintenance", "notification"])
    )
    error_message = "another subscription of the cluster"
  }

  # Without "notification", which tells of every pause and resume.
  assert {
    condition = (
      aws_db_event_subscription.instances[0].name == "orders-instances" && aws_db_event_subscription.instances[0].sns_topic == "arn:aws:sns:ca-central-1:123456789012:alerts"
      && aws_db_event_subscription.instances[0].source_type == "db-instance" && toset(aws_db_event_subscription.instances[0].source_ids) == toset(["orders-1", "orders-2"])
      && toset(aws_db_event_subscription.instances[0].event_categories) == toset(["availability", "failure", "low storage", "maintenance", "recovery"])
    )
    error_message = "another subscription of the instances"
  }
}

run "the_categories_that_you_choose" {
  command = plan

  variables {
    events = { sns_topic_arn = "arn:aws:sns:ca-central-1:123456789012:alerts", cluster_categories = ["failover"], instance_categories = ["serverless"] }
  }

  assert {
    condition = (
      toset(aws_db_event_subscription.cluster[0].event_categories) == toset(["failover"])
      && toset(aws_db_event_subscription.instances[0].event_categories) == toset(["serverless"])
    )
    error_message = "other categories"
  }
}

run "tags_on_everything_that_takes_them" {
  command = plan

  variables {
    enhanced_monitoring = {}
    events              = { sns_topic_arn = "arn:aws:sns:ca-central-1:123456789012:alerts" }
    tags                = { team = "shop" }
  }

  assert {
    condition = alltrue([
      for tags in concat(
        [aws_rds_cluster.this.tags, aws_rds_cluster_instance.this["1"].tags, aws_db_subnet_group.this.tags, aws_rds_cluster_parameter_group.this.tags],
        [aws_security_group.this[0].tags, aws_secretsmanager_secret.this[0].tags, aws_iam_role.monitoring[0].tags],
        [aws_db_event_subscription.cluster[0].tags, aws_db_event_subscription.instances[0].tags],
        [for group in aws_cloudwatch_log_group.this : group.tags],
      ) : tags == tomap({ team = "shop" })
    ])
    error_message = "a resource without the tags"
  }
}
