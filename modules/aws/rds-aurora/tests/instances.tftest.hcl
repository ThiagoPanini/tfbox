# The instances and their capacity: how many, of which class, where, and what each one takes from the call.
mock_provider "aws" {
  override_during = plan
}

variables {
  name           = "orders"
  engine         = "aurora-postgresql"
  engine_version = "17"
  capacity       = { min = 0.5, max = 4 }
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1" }
}

run "one_serverless_instance_without_being_asked" {
  command = plan

  assert {
    condition = (
      toset(keys(aws_rds_cluster_instance.this)) == toset(["1"]) && aws_rds_cluster_instance.this["1"].identifier == "orders-1"
      && aws_rds_cluster_instance.this["1"].cluster_identifier == "orders" && aws_rds_cluster_instance.this["1"].engine == "aurora-postgresql"
      && aws_rds_cluster_instance.this["1"].instance_class == "db.serverless" && aws_rds_cluster_instance.this["1"].promotion_tier == 1
      && aws_rds_cluster_instance.this["1"].db_subnet_group_name == "orders"
    )
    error_message = "another instance"
  }

  # Without it, AWS refuses to delete the last instance of a cluster that still is a replica.
  assert {
    condition     = aws_rds_cluster_instance.this["1"].force_destroy
    error_message = "the last instance of a replica would not be deleted"
  }

  # The provider gives up after 2 hours, or 90 minutes, and marks the resource to be replaced.
  assert {
    condition     = aws_rds_cluster.this.timeouts.create == "24h" && aws_rds_cluster_instance.this["1"].timeouts.create == "24h"
    error_message = "another wait"
  }

  assert {
    condition = (
      length(aws_rds_cluster.this.serverlessv2_scaling_configuration) == 1
      && aws_rds_cluster.this.serverlessv2_scaling_configuration[0].min_capacity == 0.5
      && aws_rds_cluster.this.serverlessv2_scaling_configuration[0].max_capacity == 4
    )
    error_message = "another range"
  }

  assert {
    condition     = aws_rds_cluster.this.storage_type == "aurora" && !aws_rds_cluster.this.enable_http_endpoint && aws_rds_cluster.this.backtrack_window == 0
    error_message = "more than was asked"
  }

  assert {
    condition     = output.instances["1"].name == "orders-1"
    error_message = jsonencode(output.instances)
  }
}

run "a_pause_after_5_minutes" {
  command = plan

  variables {
    capacity = { min = 0, max = 1 }
  }

  assert {
    condition = (
      aws_rds_cluster.this.serverlessv2_scaling_configuration[0].min_capacity == 0
      && aws_rds_cluster.this.serverlessv2_scaling_configuration[0].seconds_until_auto_pause == 300
    )
    error_message = "no pause, or another time"
  }
}

run "a_pause_after_the_time_that_you_say" {
  command = plan

  variables {
    capacity = { min = 0, max = 4, pause_after = 600 }
  }

  assert {
    condition     = aws_rds_cluster.this.serverlessv2_scaling_configuration[0].seconds_until_auto_pause == 600
    error_message = "another time of pause"
  }
}

# Each instance takes what it says, and the rest of the call.
run "instances_of_their_own" {
  command = plan

  variables {
    maintenance_window = "sun:05:00-sun:05:30"
    instances = {
      "1"       = {}
      "reports" = { instance_class = "db.r6g.large", promotion_tier = 15, availability_zone = "ca-central-1b", maintenance_window = "mon:05:00-mon:05:30" }
    }
  }

  # The zone that AWS would choose.
  override_resource {
    target          = aws_rds_cluster_instance.this["1"]
    override_during = plan
    values          = { availability_zone = "ca-central-1a" }
  }

  assert {
    condition = (
      aws_rds_cluster_instance.this["1"].instance_class == "db.serverless" && aws_rds_cluster_instance.this["1"].identifier == "orders-1"
      && aws_rds_cluster_instance.this["1"].preferred_maintenance_window == "sun:05:00-sun:05:30"
      && aws_rds_cluster.this.preferred_maintenance_window == "sun:05:00-sun:05:30"
    )
    error_message = "the first instance does not follow the call"
  }

  assert {
    condition = (
      aws_rds_cluster_instance.this["reports"].identifier == "orders-reports" && aws_rds_cluster_instance.this["reports"].instance_class == "db.r6g.large"
      && aws_rds_cluster_instance.this["reports"].promotion_tier == 15 && aws_rds_cluster_instance.this["reports"].availability_zone == "ca-central-1b"
      && aws_rds_cluster_instance.this["reports"].preferred_maintenance_window == "mon:05:00-mon:05:30"
    )
    error_message = "the second instance does not take what it says"
  }

  assert {
    condition     = output.instances["reports"].name == "orders-reports" && output.instances["reports"].availability_zone == "ca-central-1b"
    error_message = jsonencode(output.instances)
  }
}

# A cluster of a fixed class has no range, and the range that stays after the move has no effect.
run "a_fixed_class_without_a_range" {
  command = plan

  variables {
    instance_class = "db.t4g.medium"
    capacity       = null
  }

  assert {
    condition     = aws_rds_cluster_instance.this["1"].instance_class == "db.t4g.medium" && length(aws_rds_cluster.this.serverlessv2_scaling_configuration) == 0
    error_message = "a range without a serverless instance"
  }
}

run "a_fixed_class_keeps_the_range_that_it_has" {
  command = plan

  variables {
    instance_class = "db.r6g.large"
  }

  assert {
    condition     = aws_rds_cluster_instance.this["1"].instance_class == "db.r6g.large" && length(aws_rds_cluster.this.serverlessv2_scaling_configuration) == 1
    error_message = "the range was taken out"
  }
}

run "io_optimized" {
  command = plan

  variables {
    io_optimized = true
  }

  assert {
    condition     = aws_rds_cluster.this.storage_type == "aurora-iopt1"
    error_message = "another storage"
  }
}

# A public address is left out of the real apply because of a security boundary: the test role creates none.
run "a_public_address_only_when_written" {
  command = plan

  variables {
    publicly_accessible = true
    instances           = { "1" = { availability_zone = "ca-central-1a" }, "2" = { availability_zone = "ca-central-1b" } }
  }

  assert {
    condition     = alltrue([for instance in aws_rds_cluster_instance.this : instance.publicly_accessible])
    error_message = "an instance without the public address"
  }
}

run "no_public_address_and_the_certificate_that_you_say" {
  command = plan

  variables {
    ca_certificate = "rds-ca-rsa4096-g1"
    instances      = { "1" = { availability_zone = "ca-central-1a" }, "2" = { availability_zone = "ca-central-1b" } }
  }

  assert {
    condition     = alltrue([for instance in aws_rds_cluster_instance.this : instance.ca_cert_identifier == "rds-ca-rsa4096-g1" && !instance.publicly_accessible])
    error_message = "another certificate, or a public instance"
  }
}

# Left out of the real apply because of time: the zone that AWS chooses is not in the hands of an example, and two
# instances in one zone only give a warning.
run "warns_when_every_instance_is_in_one_zone" {
  command = plan

  variables {
    instances = { "1" = {}, "2" = {} }
  }

  override_resource {
    target          = aws_rds_cluster_instance.this
    override_during = plan
    values          = { availability_zone = "ca-central-1a" }
  }

  expect_failures = [check.instances_in_one_zone]
}

run "one_instance_is_in_one_zone_without_a_warning" {
  command = plan

  override_resource {
    target          = aws_rds_cluster_instance.this
    override_during = plan
    values          = { availability_zone = "ca-central-1a" }
  }

  assert {
    condition     = length(aws_rds_cluster_instance.this) == 1
    error_message = "more than one instance"
  }
}

run "two_zones_without_a_warning" {
  command = plan

  variables {
    instances = { "1" = { availability_zone = "ca-central-1a" }, "2" = { availability_zone = "ca-central-1b" } }
  }

  assert {
    condition     = length(aws_rds_cluster_instance.this) == 2
    error_message = "another number of instances"
  }
}
