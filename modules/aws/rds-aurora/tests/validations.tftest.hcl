# Each refusal comes only from the validation that it is about, and each condition of a validation has a run
# that needs it. check:validations proves both.
mock_provider "aws" {}

variables {
  name           = "orders"
  engine         = "aurora-postgresql"
  engine_version = "17"
  capacity       = { min = 0.5, max = 4 }
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1", client_security_group_ids = { api = "sg-1" } }
}

run "refuses_name_with_capitals" {
  command = plan

  variables {
    name = "Orders"
  }

  expect_failures = [var.name]
}

run "refuses_name_with_64_characters" {
  command = plan

  variables {
    name = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  }

  expect_failures = [var.name]
}

run "refuses_name_too_long_for_the_role" {
  command = plan

  variables {
    name                = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    enhanced_monitoring = {}
  }

  expect_failures = [var.name]
}

run "refuses_engine_of_a_single_instance" {
  command = plan

  variables {
    engine = "postgres"
  }

  expect_failures = [var.engine]
}

run "refuses_version_in_another_format" {
  command = plan

  variables {
    engine_version = "17.12.1"
  }

  expect_failures = [var.engine_version]
}

run "refuses_mysql_without_the_second_number" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8"
  }

  expect_failures = [var.engine_version]
}

run "refuses_mysql_whole_version_of_rds" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4.12"
  }

  expect_failures = [var.engine_version]
}

run "accepts_the_whole_version_of_aurora_mysql" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4.mysql_aurora.8.4.12"
  }

  assert {
    condition     = aws_rds_cluster.this.engine_version == "8.4.mysql_aurora.8.4.12"
    error_message = "the version was not passed on"
  }
}

run "refuses_class_without_db" {
  command = plan

  variables {
    instance_class = "r6g.large"
  }

  expect_failures = [var.instance_class]
}

run "refuses_capacity_min_below_half" {
  command = plan

  variables {
    capacity = { min = -0.5, max = 4 }
  }

  expect_failures = [var.capacity]
}

run "refuses_capacity_min_over_max" {
  command = plan

  variables {
    capacity = { min = 4, max = 2 }
  }

  expect_failures = [var.capacity]
}

run "refuses_capacity_max_below_1" {
  command = plan

  variables {
    capacity = { min = 0.5, max = 0.5 }
  }

  expect_failures = [var.capacity]
}

run "refuses_capacity_max_over_256" {
  command = plan

  variables {
    capacity = { min = 0.5, max = 256.5 }
  }

  expect_failures = [var.capacity]
}

run "refuses_capacity_min_between_steps" {
  command = plan

  variables {
    capacity = { min = 0.75, max = 4 }
  }

  expect_failures = [var.capacity]
}

run "refuses_capacity_max_between_steps" {
  command = plan

  variables {
    capacity = { min = 0.5, max = 4.25 }
  }

  expect_failures = [var.capacity]
}

run "refuses_pause_after_too_short" {
  command = plan

  variables {
    capacity = { min = 0, max = 4, pause_after = 299 }
  }

  expect_failures = [var.capacity]
}

run "refuses_pause_after_too_long" {
  command = plan

  variables {
    capacity = { min = 0, max = 4, pause_after = 86401 }
  }

  expect_failures = [var.capacity]
}

run "refuses_pause_after_without_a_pause" {
  command = plan

  variables {
    capacity = { min = 1, max = 4, pause_after = 600 }
  }

  expect_failures = [var.capacity]
}

run "refuses_no_capacity_with_a_serverless_instance" {
  command = plan

  variables {
    capacity = null
  }

  expect_failures = [var.capacity]
}

run "refuses_pause_that_a_fixed_class_would_stop" {
  command = plan

  variables {
    capacity  = { min = 0, max = 4 }
    instances = { "1" = { instance_class = "db.r6g.large" }, "2" = {} }
  }

  expect_failures = [var.capacity]
}

run "accepts_a_pause_next_to_a_fixed_class" {
  command = plan

  variables {
    capacity  = { min = 0, max = 4 }
    instances = { "1" = { instance_class = "db.r6g.large", availability_zone = "ca-central-1a" }, "2" = { promotion_tier = 2, availability_zone = "ca-central-1b" } }
  }

  assert {
    condition     = length(aws_rds_cluster_instance.this) == 2
    error_message = "another number of instances"
  }
}

run "refuses_no_instance" {
  command = plan

  variables {
    instances = {}
  }

  expect_failures = [var.instances]
}

run "refuses_17_instances" {
  command = plan

  variables {
    instances = { for number in range(17) : "${number}" => {} }
  }

  expect_failures = [var.instances]
}

run "refuses_instance_key_with_capitals" {
  command = plan

  variables {
    instances = { "Reports" = {} }
  }

  expect_failures = [var.instances]
}

run "refuses_instance_name_too_long" {
  command = plan

  variables {
    name = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  }

  expect_failures = [var.instances]
}

run "refuses_promotion_tier_below_0" {
  command = plan

  variables {
    instances = { "1" = { promotion_tier = -1 } }
  }

  expect_failures = [var.instances]
}

run "refuses_promotion_tier_over_15" {
  command = plan

  variables {
    instances = { "1" = { promotion_tier = 16 } }
  }

  expect_failures = [var.instances]
}

run "refuses_instance_class_without_db" {
  command = plan

  variables {
    instances = { "1" = { instance_class = "r6g.large" } }
  }

  expect_failures = [var.instances]
}

run "refuses_database_name_that_starts_with_a_digit" {
  command = plan

  variables {
    database_name = "1orders"
  }

  expect_failures = [var.database_name]
}

run "refuses_username_that_starts_with_a_digit" {
  command = plan

  variables {
    username = "1admin"
  }

  expect_failures = [var.username]
}

run "refuses_port_too_low" {
  command = plan

  variables {
    port = 80
  }

  expect_failures = [var.port]
}

run "refuses_port_too_high" {
  command = plan

  variables {
    port = 65536
  }

  expect_failures = [var.port]
}

run "refuses_alias_of_a_key" {
  command = plan

  variables {
    encryption = { kms_key_arn = "alias/orders" }
  }

  expect_failures = [var.encryption]
}

run "refuses_version_of_a_password_of_rds" {
  command = plan

  variables {
    password = { managed_by_rds = true, version = 2 }
  }

  expect_failures = [var.password]
}

run "refuses_connection_string_with_a_password_of_rds" {
  command = plan

  variables {
    password           = { managed_by_rds = true }
    connection_strings = { api = "{host}" }
  }

  expect_failures = [var.connection_strings]
}

run "refuses_unknown_placeholder" {
  command = plan

  variables {
    connection_strings = { api = "{server}" }
  }

  expect_failures = [var.connection_strings]
}

# A JSON in the URL reads as a placeholder: it goes percent-encoded.
run "refuses_a_json_in_a_url" {
  command = plan

  variables {
    connection_strings = { api = "mysql://{host}?ssl={\"rejectUnauthorized\":false}" }
  }

  expect_failures = [var.connection_strings]
}

run "refuses_reserved_connection_string" {
  command = plan

  variables {
    connection_strings = { dbClusterIdentifier = "{host}" }
  }

  expect_failures = [var.connection_strings]
}

run "refuses_placeholder_of_no_database" {
  command = plan

  variables {
    engine             = "aurora-mysql"
    engine_version     = "8.4"
    connection_strings = { api = "{database}" }
  }

  expect_failures = [var.connection_strings]
}

run "accepts_mysql_urls_without_a_database" {
  command = plan

  variables {
    engine             = "aurora-mysql"
    engine_version     = "8.4"
    connection_strings = { api = "{host}" }
  }

  assert {
    condition     = length(aws_secretsmanager_secret_version.connection) == 1
    error_message = "no connection string"
  }
}

run "accepts_the_placeholder_of_a_database_with_a_name" {
  command = plan

  variables {
    engine             = "aurora-mysql"
    engine_version     = "8.4"
    database_name      = "orders"
    connection_strings = { api = "{database}" }
  }

  assert {
    condition     = length(aws_secretsmanager_secret_version.connection) == 1
    error_message = "no connection string"
  }
}

run "refuses_one_subnet" {
  command = plan

  variables {
    subnet_ids = ["subnet-1"]
  }

  expect_failures = [var.subnet_ids]
}

run "refuses_21_subnets" {
  command = plan

  variables {
    subnet_ids = [for number in range(21) : "subnet-${number}"]
  }

  expect_failures = [var.subnet_ids]
}

run "refuses_no_security_group" {
  command = plan

  variables {
    security_group_ids = []
    security_group     = null
  }

  expect_failures = [var.security_group_ids]
}

run "refuses_address_in_the_place_of_a_range" {
  command = plan

  variables {
    security_group = { vpc_id = "vpc-1", client_cidr_ipv4 = { office = "10.0.0.1" } }
  }

  expect_failures = [var.security_group]
}

run "refuses_open_to_the_internet" {
  command = plan

  variables {
    security_group = { vpc_id = "vpc-1", client_cidr_ipv4 = { all = "0.0.0.0/0" } }
  }

  expect_failures = [var.security_group]
}

# AWS reads any range with a /0 prefix as 0.0.0.0/0.
run "refuses_open_to_the_internet_from_another_address" {
  command = plan

  variables {
    security_group = { vpc_id = "vpc-1", client_cidr_ipv4 = { all = "10.0.0.0/0" } }
  }

  expect_failures = [var.security_group]
}

run "refuses_data_api_in_a_t_class" {
  command = plan

  variables {
    data_api  = true
    instances = { "1" = {}, "2" = { instance_class = "db.t4g.medium" } }
  }

  expect_failures = [var.data_api]
}

run "refuses_too_many_days_of_backup" {
  command = plan

  variables {
    backup = { retention_in_days = 36 }
  }

  expect_failures = [var.backup]
}

run "refuses_no_day_of_backup" {
  command = plan

  variables {
    backup = { retention_in_days = 0 }
  }

  expect_failures = [var.backup]
}

run "refuses_backtrack_over_72_hours" {
  command = plan

  variables {
    engine          = "aurora-mysql"
    engine_version  = "8.4"
    backtrack_hours = 73
  }

  expect_failures = [var.backtrack_hours]
}

run "refuses_negative_backtrack" {
  command = plan

  variables {
    engine          = "aurora-mysql"
    engine_version  = "8.4"
    backtrack_hours = -1
  }

  expect_failures = [var.backtrack_hours]
}

run "refuses_backtrack_in_postgresql" {
  command = plan

  variables {
    backtrack_hours = 1
  }

  expect_failures = [var.backtrack_hours]
}

run "refuses_parameter_in_capitals" {
  command = plan

  variables {
    parameters = { Work_Mem = { value = "8192" } }
  }

  expect_failures = [var.parameters]
}

run "refuses_unknown_apply_method" {
  command = plan

  variables {
    parameters = { work_mem = { value = "8192", apply_method = "now" } }
  }

  expect_failures = [var.parameters]
}

run "refuses_log_of_mysql_in_postgresql" {
  command = plan

  variables {
    logs = { types = ["audit"] }
  }

  expect_failures = [var.logs]
}

run "refuses_log_of_postgresql_in_mysql" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4"
    logs           = { types = ["postgresql"] }
  }

  expect_failures = [var.logs]
}

run "accepts_every_log_of_mysql" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4"
    logs           = { types = ["error", "audit", "general", "slowquery", "instance", "iam-db-auth-error"] }
  }

  assert {
    condition     = length(aws_cloudwatch_log_group.this) == 6
    error_message = "another number of log groups"
  }
}

run "refuses_unknown_insights_mode" {
  command = plan

  variables {
    database_insights = { mode = "basic" }
  }

  expect_failures = [var.database_insights]
}

run "refuses_unknown_insights_retention" {
  command = plan

  variables {
    database_insights = { retention_in_days = 94 }
  }

  expect_failures = [var.database_insights]
}

run "refuses_no_day_of_insights" {
  command = plan

  variables {
    database_insights = { retention_in_days = 0 }
  }

  expect_failures = [var.database_insights]
}

run "refuses_24_months_of_insights" {
  command = plan

  variables {
    database_insights = { retention_in_days = 744 }
  }

  expect_failures = [var.database_insights]
}

run "accepts_7_days_of_insights" {
  command = plan

  variables {
    capacity          = { min = 2, max = 4 }
    database_insights = { retention_in_days = 7 }
  }

  assert {
    condition     = aws_rds_cluster.this.performance_insights_retention_period == 7
    error_message = "another retention"
  }
}

# A retention over 7 days, here and in the next run, is left out of the real apply because of cost: AWS charges for it.
run "accepts_62_days_of_insights" {
  command = plan

  variables {
    capacity          = { min = 2, max = 4 }
    database_insights = { retention_in_days = 62 }
  }

  assert {
    condition     = aws_rds_cluster.this.performance_insights_retention_period == 62
    error_message = "another retention"
  }
}

run "accepts_731_days_of_insights" {
  command = plan

  variables {
    capacity          = { min = 2, max = 4 }
    database_insights = { retention_in_days = 731 }
  }

  assert {
    condition     = aws_rds_cluster.this.performance_insights_retention_period == 731
    error_message = "another retention"
  }
}

run "refuses_unknown_monitoring_interval" {
  command = plan

  variables {
    enhanced_monitoring = { interval = 7 }
  }

  expect_failures = [var.enhanced_monitoring]
}

run "refuses_a_restore_from_nothing" {
  command = plan

  variables {
    restore = {}
  }

  expect_failures = [var.restore]
}

run "refuses_a_restore_from_two_sources" {
  command = plan

  variables {
    restore = { snapshot = "orders-final-20261227120000", clone_of = "orders" }
  }

  expect_failures = [var.restore]
}

run "refuses_a_point_in_time_of_no_cluster" {
  command = plan

  variables {
    restore = { point_in_time = { time = "2026-12-27T10:00:00Z" } }
  }

  expect_failures = [var.restore]
}

run "refuses_a_point_in_time_of_two_clusters" {
  command = plan

  variables {
    restore = { point_in_time = { source_name = "orders", source_resource_id = "cluster-ABCDEFGH" } }
  }

  expect_failures = [var.restore]
}

run "accepts_a_replica_of_a_database_without_a_first_one" {
  command = plan

  variables {
    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "postgres"
      username            = "dbadmin"
      database_name       = null
      secret_arn          = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = "11111111-1111-1111-1111-111111111111"
    }
  }
}

run "refuses_a_replica_that_is_also_restored" {
  command = plan

  variables {
    restore = { snapshot = "orders-final-20261227120000" }
    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "postgres"
      username            = "dbadmin"
      database_name       = null
      secret_arn          = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = "11111111-1111-1111-1111-111111111111"
    }
  }

  expect_failures = [var.replica_of]
}

run "refuses_a_replica_with_a_password_of_rds" {
  command = plan

  variables {
    password = { managed_by_rds = true }
    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "postgres"
      username            = "dbadmin"
      database_name       = null
      secret_arn          = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = "11111111-1111-1111-1111-111111111111"
    }
  }

  expect_failures = [var.replica_of]
}

run "refuses_a_replica_of_mysql_in_aurora_postgresql" {
  command = plan

  variables {
    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "mysql"
      username            = "dbadmin"
      database_name       = null
      secret_arn          = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = "11111111-1111-1111-1111-111111111111"
    }
  }

  expect_failures = [var.replica_of]
}

run "refuses_a_replica_of_postgres_in_aurora_mysql" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4"
    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "postgres"
      username            = "dbadmin"
      database_name       = null
      secret_arn          = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = "11111111-1111-1111-1111-111111111111"
    }
  }

  expect_failures = [var.replica_of]
}

run "refuses_a_replica_of_a_password_that_rds_keeps" {
  command = plan

  variables {
    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "postgres"
      username            = "dbadmin"
      database_name       = null
      secret_arn          = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = null
    }
  }

  expect_failures = [var.replica_of]
}

run "refuses_a_replica_of_a_database_without_a_secret" {
  command = plan

  variables {
    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "postgres"
      username            = "dbadmin"
      database_name       = null
      secret_arn          = null
      password_version_id = "11111111-1111-1111-1111-111111111111"
    }
  }

  expect_failures = [var.replica_of]
}

run "refuses_a_replica_with_another_username" {
  command = plan

  variables {
    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "postgres"
      username            = "ordersadmin"
      database_name       = null
      secret_arn          = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = "11111111-1111-1111-1111-111111111111"
    }
  }

  expect_failures = [var.replica_of]
}

run "refuses_a_replica_with_another_database_name" {
  command = plan

  variables {
    database_name = "shop"
    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "postgres"
      username            = "dbadmin"
      database_name       = "orders"
      secret_arn          = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = "11111111-1111-1111-1111-111111111111"
    }
  }

  expect_failures = [var.replica_of]
}

run "refuses_a_replica_without_the_database_name_of_the_source" {
  command = plan

  variables {
    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "postgres"
      username            = "dbadmin"
      database_name       = "orders"
      secret_arn          = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = "11111111-1111-1111-1111-111111111111"
    }
  }

  expect_failures = [var.replica_of]
}

run "refuses_a_replica_with_a_database_name_that_the_source_does_not_have" {
  command = plan

  variables {
    database_name = "orders"
    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "postgres"
      username            = "dbadmin"
      database_name       = null
      secret_arn          = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = "11111111-1111-1111-1111-111111111111"
    }
  }

  expect_failures = [var.replica_of]
}
