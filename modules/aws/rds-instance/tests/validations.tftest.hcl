# Each refusal comes only from the validation that it is about, and each condition of a validation has a run
# that needs it. check:validations proves both.
mock_provider "aws" {}

variables {
  name           = "orders"
  engine         = "postgres"
  engine_version = "17"
  instance_class = "db.t4g.micro"
  storage        = { size = 20 }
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

run "refuses_name_too_long_for_the_role" {
  command = plan

  variables {
    name                = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    enhanced_monitoring = {}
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

run "refuses_no_engine" {
  command = plan

  variables {
    engine = null
  }

  expect_failures = [var.engine]
}

run "refuses_unknown_engine" {
  command = plan

  variables {
    engine = "aurora-postgresql"
  }

  expect_failures = [var.engine]
}

run "refuses_no_engine_version" {
  command = plan

  variables {
    engine_version = null
  }

  expect_failures = [var.engine_version]
}

run "refuses_minor_version_with_automatic_upgrades" {
  command = plan

  variables {
    engine_version = "17.6"
  }

  expect_failures = [var.engine_version]
}

run "refuses_version_in_another_format" {
  command = plan

  variables {
    engine_version             = "17.6.1"
    auto_minor_version_upgrade = false
  }

  expect_failures = [var.engine_version]
}

run "refuses_version_in_another_format_during_an_upgrade" {
  command = plan

  variables {
    engine_version              = "17.6.1"
    allow_major_version_upgrade = true
  }

  expect_failures = [var.engine_version]
}

run "refuses_version_in_another_format_with_automatic_upgrades" {
  command = plan

  variables {
    engine_version = "latest"
  }

  expect_failures = [var.engine_version]
}

run "refuses_class_without_db" {
  command = plan

  variables {
    instance_class = "t4g.micro"
  }

  expect_failures = [var.instance_class]
}

run "refuses_no_storage" {
  command = plan

  variables {
    storage = null
  }

  expect_failures = [var.storage]
}

run "refuses_magnetic_storage" {
  command = plan

  variables {
    storage = { size = 20, type = "standard" }
  }

  expect_failures = [var.storage]
}

run "refuses_storage_too_small" {
  command = plan

  variables {
    storage = { size = 10 }
  }

  expect_failures = [var.storage]
}

run "refuses_storage_too_large" {
  command = plan

  variables {
    storage = { size = 65537 }
  }

  expect_failures = [var.storage]
}

run "refuses_storage_too_large_for_sqlserver" {
  command = plan

  variables {
    engine         = "sqlserver-se"
    engine_version = "16.00"
    storage        = { size = 16385 }
  }

  expect_failures = [var.storage]
}

run "refuses_storage_with_little_room_to_grow" {
  command = plan

  variables {
    storage = { size = 100, max_size = 105 }
  }

  expect_failures = [var.storage]
}

run "refuses_a_ceiling_over_what_rds_takes" {
  command = plan

  variables {
    storage = { size = 1000, max_size = 65537 }
  }

  expect_failures = [var.storage]
}

run "refuses_a_ceiling_over_what_sqlserver_takes" {
  command = plan

  variables {
    engine         = "sqlserver-se"
    engine_version = "16.00"
    storage        = { size = 1000, max_size = 16385 }
  }

  expect_failures = [var.storage]
}

run "refuses_iops_in_gp2" {
  command = plan

  variables {
    storage = { size = 100, type = "gp2", iops = 3000 }
  }

  expect_failures = [var.storage]
}

run "refuses_iops_below_400" {
  command = plan

  variables {
    storage = { size = 100, iops = 4000 }
  }

  expect_failures = [var.storage]
}

run "refuses_throughput_below_400" {
  command = plan

  variables {
    storage = { size = 100, throughput = 500 }
  }

  expect_failures = [var.storage]
}

run "refuses_throughput_in_io2" {
  command = plan

  variables {
    storage = { size = 100, type = "io2", iops = 3000, throughput = 500 }
  }

  expect_failures = [var.storage]
}

run "refuses_database_name_in_a_replica" {
  command = plan

  variables {
    engine         = null
    engine_version = null
    storage        = null
    replica_of     = { arn = "arn:aws:rds:us-east-1:123456789012:db:orders", engine = "postgres", engine_version = "17", port = 5432, database_name = "orders", secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:orders-credentials-AbCdEf", password_version_id = "11111111-1111-1111-1111-111111111111", storage = { size = 20 } }
    database_name  = "orders"
  }

  expect_failures = [var.database_name]
}

run "refuses_database_name_in_sqlserver" {
  command = plan

  variables {
    engine         = "sqlserver-ex"
    engine_version = "16.00"
    database_name  = "orders"
  }

  expect_failures = [var.database_name]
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

run "refuses_version_of_a_password_of_rds" {
  command = plan

  variables {
    password = { managed_by_rds = true, version = 2 }
  }

  expect_failures = [var.password]
}

run "refuses_password_of_rds_in_a_replica" {
  command = plan

  variables {
    engine         = null
    engine_version = null
    storage        = null
    replica_of     = { arn = "arn:aws:rds:us-east-1:123456789012:db:orders", engine = "postgres", engine_version = "17", port = 5432, database_name = "orders", secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:orders-credentials-AbCdEf", password_version_id = "11111111-1111-1111-1111-111111111111", storage = { size = 20 } }
    password       = { managed_by_rds = true }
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

run "accepts_a_percent_encoded_json_in_a_url" {
  command = plan

  variables {
    connection_strings = { api = "mysql://{host}?ssl=%7B%22rejectUnauthorized%22%3Afalse%7D" }
  }

  assert {
    condition     = length(aws_secretsmanager_secret_version.connection) == 1
    error_message = "no connection string"
  }
}

run "refuses_reserved_connection_string" {
  command = plan

  variables {
    connection_strings = { host = "{host}" }
  }

  expect_failures = [var.connection_strings]
}

run "refuses_placeholder_of_no_database" {
  command = plan

  variables {
    engine             = "mysql"
    engine_version     = "8.4"
    connection_strings = { api = "{database}" }
  }

  expect_failures = [var.connection_strings]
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

run "refuses_replica_that_is_restored" {
  command = plan

  variables {
    engine         = null
    engine_version = null
    storage        = null
    replica_of     = { arn = "arn:aws:rds:us-east-1:123456789012:db:orders", engine = "postgres", engine_version = "17", port = 5432, database_name = "orders", secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:orders-credentials-AbCdEf", password_version_id = "11111111-1111-1111-1111-111111111111", storage = { size = 20 } }
    restore        = { snapshot = "orders-1" }
  }

  expect_failures = [var.replica_of]
}

run "refuses_replica_of_a_password_of_rds" {
  command = plan

  variables {
    engine         = null
    engine_version = null
    storage        = null
    replica_of     = { arn = "arn:aws:rds:us-east-1:123456789012:db:orders", engine = "postgres", engine_version = "17", port = 5432, database_name = "orders", secret_arn = null, password_version_id = "11111111-1111-1111-1111-111111111111", storage = { size = 20 } }
  }

  expect_failures = [var.replica_of]
}

run "refuses_replica_without_the_version_of_the_password" {
  command = plan

  variables {
    engine         = null
    engine_version = null
    storage        = null
    replica_of     = { arn = "arn:aws:rds:us-east-1:123456789012:db:orders", engine = "postgres", engine_version = "17", port = 5432, database_name = "orders", secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:orders-credentials-AbCdEf", password_version_id = null, storage = { size = 20 } }
  }

  expect_failures = [var.replica_of]
}

run "refuses_replica_in_an_engine_without_them" {
  command = plan

  variables {
    engine         = null
    engine_version = null
    storage        = null
    replica_of     = { arn = "arn:aws:rds:us-east-1:123456789012:db:orders", engine = "sqlserver-se", engine_version = "16.00", port = 5432, database_name = "orders", secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:orders-credentials-AbCdEf", password_version_id = "11111111-1111-1111-1111-111111111111", storage = { size = 20 } }
  }

  expect_failures = [var.replica_of]
}

run "refuses_alias_of_a_key" {
  command = plan

  variables {
    encryption = { kms_key_arn = "alias/orders" }
  }

  expect_failures = [var.encryption]
}

run "refuses_key_without_encryption" {
  command = plan

  variables {
    encryption = { enabled = false, kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111" }
  }

  expect_failures = [var.encryption]
}

run "refuses_key_in_a_restore" {
  command = plan

  variables {
    encryption = { kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111" }
    restore    = { snapshot = "orders-1" }
  }

  expect_failures = [var.encryption]
}

run "refuses_iam_in_sqlserver" {
  command = plan

  variables {
    engine             = "sqlserver-ex"
    engine_version     = "16.00"
    iam_authentication = true
  }

  expect_failures = [var.iam_authentication]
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

run "refuses_options_in_postgres" {
  command = plan

  variables {
    options = {}
  }

  expect_failures = [var.options]
}

run "refuses_too_many_days_of_backup" {
  command = plan

  variables {
    backup = { retention_in_days = 36 }
  }

  expect_failures = [var.backup]
}

run "refuses_negative_days_of_backup" {
  command = plan

  variables {
    backup = { retention_in_days = -1 }
  }

  expect_failures = [var.backup]
}

run "refuses_copy_of_no_backup" {
  command = plan

  variables {
    backup = { retention_in_days = 0, copy = { region = "us-west-2", kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111" } }
  }

  expect_failures = [var.backup]
}

run "refuses_restore_from_nothing" {
  command = plan

  variables {
    restore = {}
  }

  expect_failures = [var.restore]
}

run "refuses_point_in_time_of_nothing" {
  command = plan

  variables {
    restore = { point_in_time = {} }
  }

  expect_failures = [var.restore]
}

run "refuses_extended_support_in_mariadb" {
  command = plan

  variables {
    engine           = "mariadb"
    engine_version   = "11.8"
    extended_support = true
  }

  expect_failures = [var.extended_support]
}

run "refuses_log_of_another_engine" {
  command = plan

  variables {
    logs = { types = ["audit"] }
  }

  expect_failures = [var.logs]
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
    database_insights = { retention_in_days = 10 }
  }

  expect_failures = [var.database_insights]
}

run "refuses_unknown_monitoring_interval" {
  command = plan

  variables {
    enhanced_monitoring = { interval = 7 }
  }

  expect_failures = [var.enhanced_monitoring]
}

run "accepts_the_whole_version_during_an_upgrade" {
  command = plan

  variables {
    engine_version              = "17.6"
    allow_major_version_upgrade = true
  }

  assert {
    condition     = aws_db_instance.this.engine_version == "17.6"
    error_message = "the version was not passed on"
  }
}

run "accepts_a_replica_without_automatic_upgrades" {
  command = plan

  variables {
    engine                     = null
    engine_version             = null
    storage                    = null
    replica_of                 = { arn = "arn:aws:rds:us-east-1:123456789012:db:orders", engine = "postgres", engine_version = "17", port = 5432, database_name = "orders", secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:orders-credentials-AbCdEf", password_version_id = "11111111-1111-1111-1111-111111111111", storage = { size = 20 } }
    auto_minor_version_upgrade = false
  }

  assert {
    condition     = !aws_db_instance.this.auto_minor_version_upgrade
    error_message = "AWS would upgrade it by itself"
  }
}

run "accepts_storage_that_does_not_grow" {
  command = plan

  variables {
    storage = { size = 100, max_size = 100 }
  }

  assert {
    condition     = aws_db_instance.this.max_allocated_storage == null
    error_message = "the storage would grow"
  }
}

run "accepts_throughput_from_400_on" {
  command = plan

  variables {
    storage = { size = 400, throughput = 500 }
  }

  assert {
    condition     = aws_db_instance.this.storage_throughput == 500
    error_message = "the throughput was not passed on"
  }
}

run "accepts_iops_below_400_in_sqlserver" {
  command = plan

  variables {
    engine         = "sqlserver-se"
    engine_version = "16.00"
    storage        = { size = 100, iops = 4000 }
  }

  assert {
    condition     = aws_db_instance.this.iops == 4000
    error_message = "the IOPS were not passed on"
  }
}

run "accepts_another_version_of_the_password" {
  command = plan

  variables {
    password = { version = 2 }
  }

  assert {
    condition     = aws_secretsmanager_secret_version.password[0].secret_string_wo_version == 2
    error_message = "the password would stay the same"
  }
}

run "accepts_the_placeholder_of_the_database_that_postgres_always_has" {
  command = plan

  variables {
    connection_strings = { api = "{database}" }
  }

  assert {
    condition     = length(aws_secretsmanager_secret_version.connection) == 1
    error_message = "no connection string"
  }
}

run "accepts_the_placeholder_of_a_database_with_a_name" {
  command = plan

  variables {
    engine             = "mysql"
    engine_version     = "8.4"
    database_name      = "orders"
    connection_strings = { api = "{database}" }
  }

  assert {
    condition     = length(aws_secretsmanager_secret_version.connection) == 1
    error_message = "no connection string"
  }
}

run "accepts_only_security_groups_that_exist" {
  command = plan

  variables {
    security_group_ids = ["sg-1"]
    security_group     = null
  }

  assert {
    condition     = aws_db_instance.this.vpc_security_group_ids == toset(["sg-1"])
    error_message = "the database has other groups"
  }
}

run "accepts_no_encryption" {
  command = plan

  variables {
    encryption = { enabled = false }
  }

  assert {
    condition     = !aws_db_instance.this.storage_encrypted
    error_message = "still encrypted"
  }
}

run "accepts_extended_support_in_mysql" {
  command = plan

  variables {
    engine           = "mysql"
    engine_version   = "8.4"
    extended_support = true
  }

  assert {
    condition     = aws_db_instance.this.engine_lifecycle_support == "open-source-rds-extended-support"
    error_message = "the version would be upgraded at the end of its support"
  }
}

run "accepts_7_days_of_insights" {
  command = plan

  variables {
    database_insights = { retention_in_days = 7 }
  }

  assert {
    condition     = aws_db_instance.this.performance_insights_retention_period == 7
    error_message = "another retention"
  }
}

run "accepts_731_days_of_insights" {
  command = plan

  variables {
    database_insights = { retention_in_days = 731 }
  }

  assert {
    condition     = aws_db_instance.this.performance_insights_retention_period == 731
    error_message = "another retention"
  }
}
