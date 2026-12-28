mock_provider "aws" {}

variables {
  name       = "orders"
  source_dir = "tests/source"
  runtime    = "python3.14"
  handler    = "handler.handle"
  role_arn   = "arn:aws:iam::123456789012:role/orders"
}

run "packages_the_source_directory" {
  command = plan

  # The names of the files are in plain text in a zip, and ISO-8859-1 has a character for every byte.
  assert {
    condition = alltrue([
      for file in ["handler.py", "lib/greeting.py"] :
      strcontains(textdecodebase64(filebase64(aws_lambda_function.this.filename), "ISO-8859-1"), file)
    ])
    error_message = "The package must have the files of the directory, with their paths inside it."
  }

  assert {
    condition     = aws_lambda_function.this.code_sha256 == filebase64sha256(aws_lambda_function.this.filename)
    error_message = "The function must be deployed again when, and only when, the package changes."
  }
}

run "leaves_out_secrets_and_compiled_files_by_default" {
  command = plan

  assert {
    condition = !anytrue([
      for file in [".env", "__pycache__"] :
      strcontains(textdecodebase64(filebase64(aws_lambda_function.this.filename), "ISO-8859-1"), file)
    ])
    error_message = "The package must not have .env files nor what running the code locally leaves behind."
  }
}

run "leaves_out_what_the_caller_excludes" {
  command = plan

  variables {
    exclude_patterns = ["lib/**"]
  }

  assert {
    condition     = !strcontains(textdecodebase64(filebase64(aws_lambda_function.this.filename), "ISO-8859-1"), "greeting.py")
    error_message = "The package must not have the files that match exclude_patterns."
  }

  assert {
    condition     = strcontains(textdecodebase64(filebase64(aws_lambda_function.this.filename), "ISO-8859-1"), ".env")
    error_message = "exclude_patterns must replace the default patterns, not add to them."
  }
}

run "builds_the_same_package_on_any_machine" {
  command = plan

  assert {
    condition     = data.archive_file.package[0].output_file_mode == "0755"
    error_message = "The package must not depend on the permissions the files have where it is built."
  }
}

run "deploys_a_ready_package_as_it_is" {
  command = plan

  variables {
    source_dir   = null
    package_file = "tests/package.zip"
  }

  assert {
    condition     = aws_lambda_function.this.filename == "tests/package.zip" && length(data.archive_file.package) == 0
    error_message = "The module must send the given file, and package nothing."
  }

  assert {
    condition     = aws_lambda_function.this.code_sha256 == filebase64sha256("tests/package.zip")
    error_message = "The function must be deployed again when the given file changes."
  }
}

run "creates_only_a_function_with_a_log_group_that_expires_by_default" {
  command = plan

  assert {
    condition = (
      aws_lambda_function.this.function_name == "orders" &&
      aws_lambda_function.this.runtime == "python3.14" &&
      aws_lambda_function.this.handler == "handler.handle" &&
      aws_lambda_function.this.role == "arn:aws:iam::123456789012:role/orders" &&
      aws_lambda_function.this.architectures == tolist(["x86_64"]) &&
      aws_lambda_function.this.timeout == 60 &&
      aws_lambda_function.this.memory_size == 128
    )
    error_message = "The function must have the given name, runtime, handler and role, and the documented defaults."
  }

  assert {
    condition     = length(aws_lambda_function.this.environment) == 0
    error_message = "No environment is expected when there are no variables."
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.name == "/aws/lambda/orders" && aws_cloudwatch_log_group.this.retention_in_days == 30
    error_message = "The log group Lambda writes to must keep the logs for 30 days."
  }

  assert {
    condition = (
      length(aws_cloudwatch_event_rule.schedule) == 0 &&
      length(aws_cloudwatch_event_target.schedule) == 0 &&
      length(aws_lambda_permission.schedule) == 0
    )
    error_message = "No schedule is expected by default."
  }
}

run "applies_the_function_settings" {
  command = plan

  variables {
    description   = "Processes orders"
    architectures = ["arm64"]
    timeout       = 900
    memory_size   = 10240
    layers        = [for version in range(1, 6) : "arn:aws:lambda:ca-central-1:123456789012:layer:orders:${version}"]
    environment_variables = {
      TABLE = "orders"
    }
  }

  assert {
    condition = (
      aws_lambda_function.this.description == "Processes orders" &&
      aws_lambda_function.this.architectures == tolist(["arm64"]) &&
      aws_lambda_function.this.timeout == 900 &&
      aws_lambda_function.this.memory_size == 10240 &&
      length(aws_lambda_function.this.layers) == 5 &&
      aws_lambda_function.this.layers[4] == "arn:aws:lambda:ca-central-1:123456789012:layer:orders:5" &&
      aws_lambda_function.this.environment[0].variables == tomap({ TABLE = "orders" })
    )
    error_message = "The function must have the given settings, up to the highest value Lambda allows."
  }
}

# Whoever waits for the function, such as an API, compares this with how long it waits.
run "tells_how_long_the_function_may_run" {
  command = plan

  variables {
    timeout = 29
  }

  assert {
    condition     = output.timeout == 29
    error_message = "The timeout output must be the time the function may run."
  }
}

run "keeps_logs_forever_only_on_request" {
  command = plan

  variables {
    log_retention_in_days = 0
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.retention_in_days == 0
    error_message = "The logs must never expire when log_retention_in_days is 0."
  }
}

run "invokes_the_function_on_a_schedule" {
  command = plan

  variables {
    schedule = { expression = "rate(5 minutes)" }
  }

  override_resource {
    target          = aws_lambda_function.this
    override_during = plan
    values = {
      arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders"
    }
  }

  override_resource {
    target          = aws_cloudwatch_event_rule.schedule[0]
    override_during = plan
    values = {
      arn = "arn:aws:events:ca-central-1:123456789012:rule/orders-trigger"
    }
  }

  assert {
    condition     = aws_cloudwatch_event_rule.schedule[0].schedule_expression == "rate(5 minutes)"
    error_message = "The rule must have the given schedule."
  }

  assert {
    condition     = startswith(aws_cloudwatch_event_rule.schedule[0].name, "orders")
    error_message = "The name of the rule must start with the name of the function."
  }

  assert {
    condition = (
      aws_cloudwatch_event_target.schedule[0].rule == aws_cloudwatch_event_rule.schedule[0].name &&
      aws_cloudwatch_event_target.schedule[0].arn == "arn:aws:lambda:ca-central-1:123456789012:function:orders"
    )
    error_message = "The rule must invoke the function."
  }

  assert {
    condition = (
      aws_lambda_permission.schedule[0].function_name == "orders" &&
      aws_lambda_permission.schedule[0].action == "lambda:InvokeFunction" &&
      aws_lambda_permission.schedule[0].principal == "events.amazonaws.com" &&
      aws_lambda_permission.schedule[0].source_arn == "arn:aws:events:ca-central-1:123456789012:rule/orders-trigger"
    )
    error_message = "Only the rule of this function may invoke it."
  }

  assert {
    condition = (
      output.name == "orders" &&
      output.arn == "arn:aws:lambda:ca-central-1:123456789012:function:orders" &&
      output.role_arn == "arn:aws:iam::123456789012:role/orders"
    )
    error_message = "The outputs must identify the function and its role."
  }
}

run "tags_every_resource" {
  command = plan

  variables {
    schedule = { expression = "cron(0 12 * * ? *)" }
    tags     = { team = "orders" }
  }

  assert {
    condition = alltrue([
      for tags in [aws_lambda_function.this.tags, aws_cloudwatch_log_group.this.tags, aws_cloudwatch_event_rule.schedule[0].tags] :
      tags == tomap({ team = "orders" })
    ])
    error_message = "The function, the log group and the rule must have the given tags."
  }
}

run "runs_outside_any_network_by_default" {
  command = plan

  assert {
    condition     = length(aws_lambda_function.this.vpc_config) == 0 && output.security_group_id == null
    error_message = "A function must join no network and get no security group unless asked."
  }
}

run "joins_a_network_with_security_groups_that_exist" {
  command = plan

  variables {
    vpc = {
      subnet_ids         = ["subnet-a", "subnet-b"]
      security_group_ids = ["sg-shared"]
    }
  }

  assert {
    condition = (
      toset(aws_lambda_function.this.vpc_config[0].subnet_ids) == toset(["subnet-a", "subnet-b"]) &&
      toset(aws_lambda_function.this.vpc_config[0].security_group_ids) == toset(["sg-shared"]) &&
      output.security_group_id == null
    )
    error_message = "The function must be in the given subnets with the given security groups, and the module must create none."
  }
}

# Not in the real apply, because of time: AWS keeps the network interfaces of a function, and with them
# its security group, for up to 35 minutes, and the cleanup of the tests only retries for 8.
run "creates_a_security_group_of_its_own_with_only_the_given_egress_rules" {
  command = plan

  variables {
    tags = { team = "orders" }
    vpc = {
      subnet_ids = ["subnet-a"]
      security_group = {
        vpc_id = "vpc-main"
        egress_rules = {
          database = { ip_protocol = "tcp", from_port = 5432, to_port = 5432, referenced_security_group_id = "sg-database", description = "To the database" }
          internal = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "10.0.0.0/16" }
          ipv6     = { ip_protocol = "-1", cidr_ipv6 = "fd00:1234::/32" }
          s3       = { ip_protocol = "tcp", from_port = 443, to_port = 443, prefix_list_id = "pl-s3" }
        }
      }
    }
  }

  override_resource {
    target          = aws_security_group.this[0]
    override_during = plan
    values = {
      id = "sg-own"
    }
  }

  assert {
    condition = (
      aws_security_group.this[0].name == "orders" &&
      aws_security_group.this[0].description == "Lambda function of the same name" &&
      aws_security_group.this[0].vpc_id == "vpc-main" &&
      aws_security_group.this[0].tags == tomap({ team = "orders" })
    )
    error_message = "The group must have the name and the tags of the function, a fixed description and the given VPC."
  }

  assert {
    condition = (
      length(aws_vpc_security_group_egress_rule.this) == 4 &&
      alltrue([for rule in aws_vpc_security_group_egress_rule.this : rule.security_group_id == "sg-own"]) &&
      aws_vpc_security_group_egress_rule.this["database"].referenced_security_group_id == "sg-database" &&
      aws_vpc_security_group_egress_rule.this["database"].description == "To the database" &&
      aws_vpc_security_group_egress_rule.this["database"].ip_protocol == "tcp" &&
      aws_vpc_security_group_egress_rule.this["database"].from_port == 5432 &&
      aws_vpc_security_group_egress_rule.this["database"].to_port == 5432 &&
      aws_vpc_security_group_egress_rule.this["internal"].cidr_ipv4 == "10.0.0.0/16" &&
      aws_vpc_security_group_egress_rule.this["ipv6"].cidr_ipv6 == "fd00:1234::/32" &&
      aws_vpc_security_group_egress_rule.this["s3"].prefix_list_id == "pl-s3"
    )
    error_message = "The group must have the given egress rules."
  }

  assert {
    condition = (
      toset(aws_lambda_function.this.vpc_config[0].security_group_ids) == toset(["sg-own"]) &&
      output.security_group_id == "sg-own"
    )
    error_message = "The function must use the group, and the output must give it, for whoever it reaches to let it in."
  }
}

# The same reason as the run above for being out of the real apply.
run "uses_its_own_security_group_along_with_the_ones_that_exist" {
  command = plan

  variables {
    vpc = {
      subnet_ids         = ["subnet-a"]
      security_group_ids = ["sg-shared"]
      security_group     = { vpc_id = "vpc-main", egress_rules = {} }
    }
  }

  override_resource {
    target          = aws_security_group.this[0]
    override_during = plan
    values = {
      id = "sg-own"
    }
  }

  assert {
    condition = (
      toset(aws_lambda_function.this.vpc_config[0].security_group_ids) == toset(["sg-shared", "sg-own"]) &&
      length(aws_vpc_security_group_egress_rule.this) == 0
    )
    error_message = "The function must use both, and a group with no egress rules lets nothing out."
  }
}

run "accepts_a_name_of_64_characters_when_there_is_no_schedule" {
  command = plan

  variables {
    name = join("", [for _ in range(64) : "x"])
  }

  assert {
    condition     = length(output.name) == 64
    error_message = "The suffix of the schedule must only count towards the limit when there is a schedule."
  }
}

run "every_name_fits_the_prefix_of_the_real_apply" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix = "tfbox-test-12345-1-lambda-function-"
  }

  # The simulated provider lists no zone, and the example puts the function in the first two.
  override_data {
    target = data.aws_availability_zones.available
    values = {
      names = ["ca-central-1a", "ca-central-1b"]
    }
  }

  assert {
    condition     = output.name == "tfbox-test-12345-1-lambda-function-complete"
    error_message = "The names of the example must fit the limits of AWS after the prefix the CI gives."
  }
}

run "rejects_a_name_with_a_dot" {
  command = plan

  variables {
    name = "orders.v1"
  }

  expect_failures = [var.name]
}

run "rejects_a_name_too_long_for_the_suffix_of_the_schedule" {
  command = plan

  variables {
    name     = join("", [for _ in range(57) : "x"])
    schedule = { expression = "rate(5 minutes)" }
  }

  expect_failures = [var.name]
}

run "rejects_a_long_description" {
  command = plan

  variables {
    description = join("", [for _ in range(257) : "x"])
  }

  expect_failures = [var.description]
}

run "rejects_a_directory_along_with_a_ready_package" {
  command = plan

  variables {
    package_file = "tests/package.zip"
  }

  expect_failures = [var.source_dir]
}

run "rejects_neither_a_directory_nor_a_ready_package" {
  command = plan

  variables {
    source_dir = null
  }

  expect_failures = [var.source_dir]
}

run "rejects_a_package_that_does_not_exist" {
  command = plan

  variables {
    source_dir   = null
    package_file = "tests/missing.zip"
  }

  expect_failures = [var.package_file]
}

run "rejects_a_text_in_place_of_the_package" {
  command = plan

  variables {
    source_dir   = null
    package_file = "tests/source/handler.py"
  }

  expect_failures = [var.package_file]
}

run "rejects_exclude_patterns_with_a_ready_package" {
  command = plan

  variables {
    source_dir       = null
    package_file     = "tests/package.zip"
    exclude_patterns = ["lib/**"]
  }

  expect_failures = [var.exclude_patterns]
}

run "rejects_a_source_directory_that_does_not_exist" {
  command = plan

  variables {
    source_dir = "tests/missing"
  }

  expect_failures = [var.source_dir]
}

run "rejects_a_handler_with_a_space" {
  command = plan

  variables {
    handler = "handler handle"
  }

  expect_failures = [var.handler]
}

run "rejects_a_role_name_in_place_of_its_arn" {
  command = plan

  variables {
    role_arn = "orders"
  }

  expect_failures = [var.role_arn]
}

run "rejects_two_architectures" {
  command = plan

  variables {
    architectures = ["x86_64", "arm64"]
  }

  expect_failures = [var.architectures]
}

run "rejects_a_long_timeout" {
  command = plan

  variables {
    timeout = 901
  }

  expect_failures = [var.timeout]
}

run "rejects_a_timeout_of_zero" {
  command = plan

  variables {
    timeout = 0
  }

  expect_failures = [var.timeout]
}

run "rejects_too_little_memory" {
  command = plan

  variables {
    memory_size = 127
  }

  expect_failures = [var.memory_size]
}

run "rejects_too_much_memory" {
  command = plan

  variables {
    memory_size = 10241
  }

  expect_failures = [var.memory_size]
}

run "rejects_a_sixth_layer" {
  command = plan

  variables {
    layers = [for version in range(1, 7) : "arn:aws:lambda:ca-central-1:123456789012:layer:orders:${version}"]
  }

  expect_failures = [var.layers]
}

run "rejects_a_retention_cloudwatch_does_not_offer" {
  command = plan

  variables {
    log_retention_in_days = 31
  }

  expect_failures = [var.log_retention_in_days]
}

run "rejects_a_schedule_that_is_neither_cron_nor_rate" {
  command = plan

  variables {
    schedule = { expression = "0 12 * * *" }
  }

  expect_failures = [var.schedule]
}

run "rejects_a_network_without_subnets" {
  command = plan

  variables {
    vpc = { subnet_ids = [], security_group_ids = ["sg-shared"] }
  }

  expect_failures = [var.vpc]
}

run "rejects_a_network_without_security_groups" {
  command = plan

  variables {
    vpc = { subnet_ids = ["subnet-a"] }
  }

  expect_failures = [var.vpc]
}

run "rejects_an_egress_rule_without_destination" {
  command = plan

  variables {
    vpc = {
      subnet_ids     = ["subnet-a"]
      security_group = { vpc_id = "vpc-main", egress_rules = { all = { ip_protocol = "-1" } } }
    }
  }

  expect_failures = [var.vpc]
}

run "rejects_an_egress_rule_with_two_destinations" {
  command = plan

  variables {
    vpc = {
      subnet_ids     = ["subnet-a"]
      security_group = { vpc_id = "vpc-main", egress_rules = { all = { ip_protocol = "-1", cidr_ipv4 = "10.0.0.0/16", prefix_list_id = "pl-s3" } } }
    }
  }

  expect_failures = [var.vpc]
}
