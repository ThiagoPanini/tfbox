mock_provider "aws" {}

override_resource {
  target          = aws_subnet.public["us-east-1b"]
  override_during = plan
  values          = { id = "subnet-public-b" }
}

override_resource {
  target          = aws_subnet.public["us-east-1f"]
  override_during = plan
  values          = { id = "subnet-public-f" }
}

override_resource {
  target          = aws_subnet.private["us-east-1b"]
  override_during = plan
  values          = { id = "subnet-private-b" }
}

override_resource {
  target          = aws_subnet.private["us-east-1f"]
  override_during = plan
  values          = { id = "subnet-private-f" }
}

override_resource {
  target          = aws_subnet.isolated["us-east-1b"]
  override_during = plan
  values          = { id = "subnet-isolated-b" }
}

override_resource {
  target          = aws_subnet.isolated["us-east-1f"]
  override_during = plan
  values          = { id = "subnet-isolated-f" }
}

variables {
  name               = "apps"
  cidr_block         = "10.0.0.0/16"
  availability_zones = ["us-east-1a", "us-east-1b"]
}

run "divides_the_range_by_layer_and_zone" {
  command = plan

  assert {
    condition     = aws_vpc.this.cidr_block == "10.0.0.0/16"
    error_message = "The VPC must have the given range."
  }

  assert {
    condition = output.subnet_cidr_blocks == {
      public   = { "us-east-1a" = "10.0.0.0/21", "us-east-1b" = "10.0.8.0/21" }
      private  = { "us-east-1a" = "10.0.64.0/21", "us-east-1b" = "10.0.72.0/21" }
      isolated = { "us-east-1a" = "10.0.128.0/21", "us-east-1b" = "10.0.136.0/21" }
    }
    error_message = "Each layer must have a quarter of the range, and each zone the eighth of its letter."
  }
}

# The order only decides the order of the lists, and the place of a subnet comes from the letter.
run "keeps_the_range_of_a_zone_whatever_the_other_zones_are" {
  command = plan

  variables {
    availability_zones = ["us-east-1f", "us-east-1b"]
  }

  assert {
    condition = output.subnet_cidr_blocks == {
      public   = { "us-east-1b" = "10.0.8.0/21", "us-east-1f" = "10.0.40.0/21" }
      private  = { "us-east-1b" = "10.0.72.0/21", "us-east-1f" = "10.0.104.0/21" }
      isolated = { "us-east-1b" = "10.0.136.0/21", "us-east-1f" = "10.0.168.0/21" }
    }
    error_message = "A zone must keep its ranges when the others come, go or move."
  }

  assert {
    condition = (
      output.public_subnet_ids == ["subnet-public-f", "subnet-public-b"]
      && output.private_subnet_ids == ["subnet-private-f", "subnet-private-b"]
      && output.isolated_subnet_ids == ["subnet-isolated-f", "subnet-isolated-b"]
    )
    error_message = "The lists of subnets must be in the order of availability_zones."
  }
}

# A /22 is the smallest range that gives each subnet a /27, the minimum of an Application Load Balancer.
run "divides_the_smallest_range_it_can" {
  command = plan

  variables {
    cidr_block = "10.0.4.0/22"
  }

  assert {
    condition     = output.subnet_cidr_blocks.isolated == { "us-east-1a" = "10.0.6.0/27", "us-east-1b" = "10.0.6.32/27" }
    error_message = "A /22 must be divided into /27 subnets."
  }
}

run "takes_the_ranges_as_written_in_a_range_too_small_to_divide" {
  command = plan

  variables {
    cidr_block = "10.9.0.0/24"
    subnet_cidr_blocks = {
      public   = { "us-east-1a" = "10.9.0.0/27", "us-east-1b" = "10.9.0.32/27" }
      private  = { "us-east-1a" = "10.9.0.64/27", "us-east-1b" = "10.9.0.96/27" }
      isolated = { "us-east-1a" = "10.9.0.128/28", "us-east-1b" = "10.9.0.144/28" }
    }
  }

  assert {
    condition = output.subnet_cidr_blocks == {
      public   = { "us-east-1a" = "10.9.0.0/27", "us-east-1b" = "10.9.0.32/27" }
      private  = { "us-east-1a" = "10.9.0.64/27", "us-east-1b" = "10.9.0.96/27" }
      isolated = { "us-east-1a" = "10.9.0.128/28", "us-east-1b" = "10.9.0.144/28" }
    }
    error_message = "The written ranges must be used as they are."
  }
}

run "rejects_a_range_that_does_not_start_at_its_first_address" {
  command = plan

  variables {
    cidr_block = "10.0.5.0/16"
  }

  expect_failures = [var.cidr_block]
}

run "rejects_what_is_not_a_range" {
  command = plan

  variables {
    cidr_block = "ten"
  }

  expect_failures = [var.cidr_block]
}

run "rejects_an_ipv6_range" {
  command = plan

  variables {
    cidr_block = "2001:db8::/20"
  }

  expect_failures = [var.cidr_block]
}

run "rejects_a_range_larger_than_aws_accepts" {
  command = plan

  variables {
    cidr_block = "10.0.0.0/15"
  }

  expect_failures = [var.cidr_block]
}

run "rejects_a_range_smaller_than_aws_accepts" {
  command = plan

  variables {
    cidr_block = "10.0.0.0/29"
  }

  expect_failures = [var.cidr_block]
}

run "rejects_a_range_too_small_to_divide" {
  command = plan

  variables {
    cidr_block = "10.0.0.0/23"
  }

  expect_failures = [var.cidr_block]
}

run "rejects_a_local_zone" {
  command = plan

  variables {
    availability_zones = ["us-east-1-bos-1a", "us-east-1-bos-1b"]
  }

  expect_failures = [var.availability_zones]
}

run "rejects_a_single_zone" {
  command = plan

  variables {
    availability_zones = ["us-east-1a"]
  }

  expect_failures = [var.availability_zones]
}

run "rejects_a_repeated_zone" {
  command = plan

  variables {
    availability_zones = ["us-east-1a", "us-east-1a"]
  }

  expect_failures = [var.availability_zones]
}

run "rejects_zones_of_two_regions" {
  command = plan

  variables {
    availability_zones = ["us-east-1a", "us-west-2b"]
  }

  expect_failures = [var.availability_zones]
}

run "rejects_written_ranges_without_one_of_the_zones" {
  command = plan

  variables {
    subnet_cidr_blocks = {
      public   = { "us-east-1a" = "10.0.0.0/24" }
      private  = { "us-east-1a" = "10.0.1.0/24", "us-east-1b" = "10.0.2.0/24" }
      isolated = { "us-east-1a" = "10.0.3.0/24", "us-east-1b" = "10.0.4.0/24" }
    }
  }

  expect_failures = [var.subnet_cidr_blocks]
}

run "rejects_written_ranges_with_a_zone_too_many" {
  command = plan

  variables {
    subnet_cidr_blocks = {
      public   = { "us-east-1a" = "10.0.0.0/24", "us-east-1b" = "10.0.1.0/24" }
      private  = { "us-east-1a" = "10.0.2.0/24", "us-east-1b" = "10.0.3.0/24" }
      isolated = { "us-east-1a" = "10.0.4.0/24", "us-east-1b" = "10.0.5.0/24", "us-east-1c" = "10.0.6.0/24" }
    }
  }

  expect_failures = [var.subnet_cidr_blocks]
}

run "rejects_a_written_range_that_is_not_ipv4" {
  command = plan

  variables {
    subnet_cidr_blocks = {
      public   = { "us-east-1a" = "10.0.0.0/24", "us-east-1b" = "10.0.1.0/24" }
      private  = { "us-east-1a" = "10.0.2.0/24", "us-east-1b" = "10.0.3.0/24" }
      isolated = { "us-east-1a" = "10.0.4.0/24", "us-east-1b" = "2001:db8::/64" }
    }
  }

  expect_failures = [var.subnet_cidr_blocks]
}
