# The disk, the parameters, the options and what else of the engine a call chooses.
mock_provider "aws" {
  override_during = plan
}

variables {
  name           = "orders"
  engine         = "mysql"
  engine_version = "8.4"
  instance_class = "db.t4g.micro"
  storage        = { size = 20 }
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1" }
}

run "a_gp3_disk_that_grows_up_to_twice_its_size" {
  command = plan

  assert {
    condition     = aws_db_instance.this.storage_type == "gp3" && aws_db_instance.this.allocated_storage == 20 && aws_db_instance.this.max_allocated_storage == 40
    error_message = "another disk"
  }
}

run "a_disk_that_does_not_grow" {
  command = plan

  variables {
    storage = { size = 100, max_size = 100 }
  }

  assert {
    condition     = aws_db_instance.this.max_allocated_storage == null
    error_message = "the disk would grow"
  }
}

# Disks of this size are left out of the real apply because of cost.
run "the_growth_stops_at_the_most_that_the_engine_takes" {
  command = plan

  variables {
    storage = { size = 40000 }
  }

  assert {
    condition     = aws_db_instance.this.max_allocated_storage == 65536
    error_message = "a ceiling that AWS refuses: ${coalesce(aws_db_instance.this.max_allocated_storage, 0)}"
  }
}

run "no_growth_when_the_limit_leaves_less_than_10_percent" {
  command = plan

  variables {
    storage = { size = 60000 }
  }

  assert {
    condition     = aws_db_instance.this.max_allocated_storage == null
    error_message = "a ceiling that AWS refuses: ${coalesce(aws_db_instance.this.max_allocated_storage, 0)}"
  }
}

# SQL Server is left out of the real apply because of time: see engines.tftest.hcl.
run "sqlserver_takes_a_smaller_disk" {
  command = plan

  variables {
    engine         = "sqlserver-se"
    engine_version = "16.00"
    instance_class = "db.m7i.large"
    storage        = { size = 10000 }
  }

  assert {
    condition     = aws_db_instance.this.max_allocated_storage == 16384
    error_message = "a ceiling that AWS refuses: ${coalesce(aws_db_instance.this.max_allocated_storage, 0)}"
  }
}

# IOPS and throughput are left out of the real apply because of cost: gp3 only takes them from 400 GiB on, and io1 and io2 start at 100 GiB and are paid by the IOPS.
run "a_disk_with_its_own_numbers" {
  command = plan

  variables {
    storage = { size = 400, max_size = 1000, iops = 16000, throughput = 500 }
  }

  assert {
    condition     = aws_db_instance.this.max_allocated_storage == 1000 && aws_db_instance.this.iops == 16000 && aws_db_instance.this.storage_throughput == 500
    error_message = "other numbers"
  }
}

# Provisioned IOPS are left out of the real apply because of cost.
run "a_disk_with_provisioned_iops" {
  command = plan

  variables {
    storage = { size = 100, type = "io2", iops = 3000 }
  }

  assert {
    condition     = aws_db_instance.this.storage_type == "io2" && aws_db_instance.this.iops == 3000
    error_message = "another disk"
  }
}

run "parameters_of_the_engine" {
  command = plan

  variables {
    parameters = { slow_query_log = { value = "1" }, performance_schema = { value = "1", apply_method = "pending-reboot" } }
  }

  assert {
    condition = (
      toset([for parameter in aws_db_parameter_group.this.parameter : "${parameter.name}=${parameter.value},${parameter.apply_method}"])
      == toset(["require_secure_transport=1,immediate", "slow_query_log=1,immediate", "performance_schema=1,pending-reboot"])
    )
    error_message = jsonencode(aws_db_parameter_group.this.parameter)
  }
}

# What the call writes wins over the TLS parameter of the module.
run "a_parameter_of_tls_of_yours" {
  command = plan

  variables {
    parameters = { require_secure_transport = { value = "0" } }
  }

  assert {
    condition     = one(aws_db_parameter_group.this.parameter).value == "0"
    error_message = jsonencode(aws_db_parameter_group.this.parameter)
  }
}

run "no_option_group_unless_asked" {
  command = plan

  assert {
    condition     = length(aws_db_option_group.this) == 0
    error_message = "an option group without options"
  }
}

run "an_option_group" {
  command = plan

  override_resource {
    target          = aws_db_option_group.this[0]
    override_during = plan
    values          = { name = "orders-8-4-20261227" }
  }

  variables {
    options = {
      MARIADB_AUDIT_PLUGIN = { settings = { SERVER_AUDIT_EVENTS = "CONNECT" } }
      MEMCACHED            = { port = 11211, security_group_ids = ["sg-1"] }
    }
  }

  # With a suffix of its own: the group stays behind when a snapshot needs it, which skip_destroy tells Terraform.
  assert {
    condition = (
      aws_db_option_group.this[0].name_prefix == "orders-8-4-" && aws_db_option_group.this[0].engine_name == "mysql"
      && aws_db_option_group.this[0].major_engine_version == "8.4" && aws_db_option_group.this[0].skip_destroy
      && aws_db_instance.this.option_group_name == "orders-8-4-20261227"
    )
    error_message = "another option group"
  }

  assert {
    condition = alltrue([
      for option in aws_db_option_group.this[0].option : option.option_name == "MEMCACHED" ? (
        option.port == 11211 && option.vpc_security_group_memberships == toset(["sg-1"])
        ) : (
        one(option.option_settings).name == "SERVER_AUDIT_EVENTS" && one(option.option_settings).value == "CONNECT"
      )
    ])
    error_message = "other options"
  }
}

# An empty group is how the last option is taken out: AWS does not take a group out of a database.
run "an_empty_option_group_without_a_final_snapshot" {
  command = plan

  variables {
    options        = {}
    final_snapshot = false
  }

  assert {
    condition     = length(aws_db_option_group.this) == 1 && length(aws_db_option_group.this[0].option) == 0 && !aws_db_option_group.this[0].skip_destroy
    error_message = "no empty group, or one that stays behind"
  }
}

# Feature roles are left out of the real apply because of cost: MySQL, which `complete` uses, has none, so they would
# take a third database.
run "roles_for_features_of_the_engine" {
  command = plan

  variables {
    engine            = "postgres"
    engine_version    = "17"
    feature_role_arns = { s3Import = "arn:aws:iam::123456789012:role/import", Lambda = "arn:aws:iam::123456789012:role/invoke" }
  }

  assert {
    condition = (
      toset(keys(aws_db_instance_role_association.this)) == toset(["s3Import", "Lambda"])
      && aws_db_instance_role_association.this["s3Import"].feature_name == "s3Import" && aws_db_instance_role_association.this["s3Import"].role_arn == "arn:aws:iam::123456789012:role/import"
      && aws_db_instance_role_association.this["s3Import"].db_instance_identifier == "orders"
    )
    error_message = "other associations"
  }
}

run "the_certificate_of_the_region_unless_asked" {
  command = plan

  variables {
    ca_certificate = "rds-ca-rsa4096-g1"
  }

  assert {
    condition     = aws_db_instance.this.ca_cert_identifier == "rds-ca-rsa4096-g1"
    error_message = "another certificate"
  }
}
