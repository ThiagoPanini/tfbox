mock_provider "aws" {
  # The references and the policies name the secret, and the references also name the version.
  mock_resource "aws_secretsmanager_secret" {
    defaults = {
      arn    = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-AbCdEf"
      region = "ca-central-1"
    }
    override_during = plan
  }

  mock_resource "aws_secretsmanager_secret_version" {
    defaults        = { version_id = "11111111-2222-3333-4444-555555555555" }
    override_during = plan
  }
}

variables {
  name = "orders"
}

run "creates_an_empty_secret_by_default" {
  command = plan

  assert {
    condition = (
      output.name == "orders" &&
      output.arn == "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-AbCdEf" &&
      aws_secretsmanager_secret.this.description == "" &&
      aws_secretsmanager_secret.this.kms_key_id == null &&
      aws_secretsmanager_secret.this.recovery_window_in_days == 30 &&
      length(aws_secretsmanager_secret.this.replica) == 0
    )
    error_message = "The secret must have the name that was given, the key of AWS, 30 days to be restored and no replica."
  }

  assert {
    condition     = length(aws_secretsmanager_secret_version.initial) == 0 && length(aws_secretsmanager_secret_version.key) == 0
    error_message = "Without keys, no version may be written: whoever reads the whole secret would get {} for the value."
  }

  assert {
    condition     = length(output.ecs_secrets) == 0 && length(output.version_ids) == 0 && length(output.replica_arns) == 0
    error_message = "Without keys and replicas, the outputs must be empty."
  }

  assert {
    condition = (
      length(aws_secretsmanager_secret_policy.this) == 0 &&
      length(aws_secretsmanager_secret_rotation.this) == 0 &&
      length(aws_lambda_permission.rotation) == 0
    )
    error_message = "The policy and the rotation must be off by default."
  }
}

run "never_writes_the_current_version" {
  command = plan

  variables {
    keys = {
      SESSION_SECRET = { generated = {} }
      ACCESS_KEY     = { given = {} }
      EMAIL_API_KEY  = {}
    }
    values = { ACCESS_KEY = "example-value" }
  }

  assert {
    condition = alltrue([
      for version in concat(aws_secretsmanager_secret_version.initial, values(aws_secretsmanager_secret_version.key)) :
      !contains(version.version_stages, "AWSCURRENT")
    ])
    error_message = "The current version belongs to the keys written outside."
  }

  assert {
    condition = (
      aws_secretsmanager_secret_version.initial[0].version_stages == toset(["initial"]) &&
      aws_secretsmanager_secret_version.initial[0].secret_string_wo_version == 1
    )
    error_message = "The first version must have a label of its own, so that AWS does not delete it, and never be written again."
  }

  assert {
    condition     = toset(keys(aws_secretsmanager_secret_version.key)) == toset(["ACCESS_KEY", "SESSION_SECRET"])
    error_message = "Each key that Terraform writes must be in a version of its own, and the others in none."
  }
}

# These numbers decide when a value is written again. If they change without a change in keys, whoever
# updates the module has every key drawn again.
run "keeps_the_number_of_each_key" {
  command = plan

  variables {
    keys = {
      DEFAULT = { generated = {} }
      AGAIN   = { generated = { version = 2 } }
      LONGER  = { generated = { length = 64 } }
      SYMBOLS = { generated = { special_characters = "-_" } }
      GIVEN   = { given = {} }
      BY_ID   = { given = { version = "AbCdEf" } }
    }
    values = { GIVEN = "example-value", BY_ID = "example-value" }
  }

  assert {
    condition = { for key, version in aws_secretsmanager_secret_version.key : key => version.secret_string_wo_version } == {
      DEFAULT = 54777799
      AGAIN   = 147992516
      LONGER  = 54585362
      SYMBOLS = 36549213
      GIVEN   = 154051762
      BY_ID   = 211221681
    }
    error_message = "The numbers must be always the same."
  }

  assert {
    condition = alltrue([
      for key, version in aws_secretsmanager_secret_version.key :
      version.version_stages == toset(["${key}-${version.secret_string_wo_version}"])
    ])
    error_message = "The label must have the name and the number of the key, so that no two versions have the same."
  }
}

# A plan does not show what goes to a write-only argument, and a test cannot see it there.
run "writes_each_key_alone" {
  command = plan

  variables {
    keys = {
      SESSION_SECRET = { generated = {} }
      SIGNING_KEY    = { generated = { length = 64, special_characters = "-_" } }
      ACCESS_KEY     = { given = {} }
      EMAIL_API_KEY  = {}
    }
    values = { ACCESS_KEY = "with \"quotes\", <symbols> & accents: é" }
  }

  assert {
    condition     = can(regex("^\\{\"SESSION_SECRET\":\"[0-9A-Za-z]{32}\"\\}$", local.texts["SESSION_SECRET"]))
    error_message = "By default, 32 letters and digits must be drawn."
  }

  assert {
    condition = (
      can(regex("^\\{\"SIGNING_KEY\":\"[0-9A-Za-z_-]{64}\"\\}$", local.texts["SIGNING_KEY"])) &&
      can(regex(":\".*[_-].*\"", local.texts["SIGNING_KEY"]))
    )
    error_message = "The value must have the length that was asked for, and at least one of the symbols."
  }

  assert {
    condition = alltrue([
      for class in ["[a-z]", "[A-Z]", "[0-9]"] :
      can(regex(class, jsondecode(local.texts["SESSION_SECRET"]).SESSION_SECRET))
    ])
    error_message = "Each value must have a lower case letter, an upper case letter and a digit."
  }

  assert {
    condition     = jsondecode(local.texts["ACCESS_KEY"]) == { ACCESS_KEY = "with \"quotes\", <symbols> & accents: é" }
    error_message = "A value that was given must arrive as it is."
  }

  assert {
    condition     = toset(keys(local.texts)) == toset(["ACCESS_KEY", "SESSION_SECRET", "SIGNING_KEY"])
    error_message = "A key written outside must not be written by the module."
  }
}

run "refers_to_each_key" {
  command = plan

  variables {
    keys = {
      SESSION_SECRET = { generated = {} }
      EMAIL_API_KEY  = {}
    }
  }

  assert {
    condition = output.ecs_secrets == {
      SESSION_SECRET = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-AbCdEf:SESSION_SECRET::11111111-2222-3333-4444-555555555555"
      EMAIL_API_KEY  = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-AbCdEf:EMAIL_API_KEY::"
    }
    error_message = "A key that Terraform writes must be read in its version, and one written outside in the current one."
  }

  assert {
    condition     = output.version_ids == { SESSION_SECRET = "11111111-2222-3333-4444-555555555555" }
    error_message = "Only the keys that Terraform writes have a version to tell."
  }
}

run "takes_a_null_as_the_default" {
  command = plan

  variables {
    description             = null
    keys                    = null
    values                  = null
    encryption              = null
    recovery_window_in_days = null
    replicas                = null
    tags                    = null
  }

  assert {
    condition     = aws_secretsmanager_secret.this.recovery_window_in_days == 30 && length(aws_secretsmanager_secret_version.initial) == 0
    error_message = "A null must mean the default of the module."
  }
}

run "carries_the_description_and_the_tags" {
  command = plan

  variables {
    description = "Keys of the orders service."
    tags        = { team = "orders" }
  }

  assert {
    condition = (
      aws_secretsmanager_secret.this.description == "Keys of the orders service." &&
      aws_secretsmanager_secret.this.tags == tomap({ team = "orders" })
    )
    error_message = "The secret must have the description and the tags that were given."
  }
}

# Out of the real apply for being a security boundary: the test role creates no KMS key.
run "encrypts_with_the_given_key" {
  command = plan

  variables {
    encryption = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" }
    replicas   = { us-east-2 = { kms_key_arn = "arn:aws:kms:us-east-2:123456789012:key/11111111-2222-3333-4444-555555555555" } }
  }

  assert {
    condition = (
      aws_secretsmanager_secret.this.kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" &&
      one(aws_secretsmanager_secret.this.replica).kms_key_id == "arn:aws:kms:us-east-2:123456789012:key/11111111-2222-3333-4444-555555555555"
    )
    error_message = "The secret and its replica must have the keys of their regions."
  }
}

# The real apply gives this name to a new secret. Taking a key of yours out with it stays out: the test role
# creates no KMS key (security boundary).
run "goes_back_to_the_key_of_aws" {
  command = plan

  variables {
    encryption = { kms_key_arn = "alias/aws/secretsmanager" }
  }

  assert {
    condition     = aws_secretsmanager_secret.this.kms_key_id == "alias/aws/secretsmanager"
    error_message = "The name of the key of AWS must be accepted: without it, AWS keeps the former key."
  }
}

run "deletes_at_once_on_request" {
  command = plan

  variables {
    recovery_window_in_days = 0
  }

  assert {
    condition     = aws_secretsmanager_secret.this.recovery_window_in_days == 0
    error_message = "With 0, the secret must be deleted without a window to be restored."
  }
}

run "refuses_public_access" {
  command = plan

  variables {
    access_policy = { json = "{}" }
  }

  assert {
    condition = (
      aws_secretsmanager_secret_policy.this[0].block_public_policy &&
      aws_secretsmanager_secret_policy.this[0].policy == "{}"
    )
    error_message = "AWS must check that the policy does not open the secret to the public."
  }
}

run "reads_the_policy_from_a_file" {
  command = plan

  variables {
    access_policy = { file = "tests/access-policy.json" }
  }

  assert {
    condition     = jsondecode(aws_secretsmanager_secret_policy.this[0].policy).Statement[0].Action == "secretsmanager:GetSecretValue"
    error_message = "The policy must be the one in the file."
  }
}

run "copies_the_secret_to_other_regions" {
  command = plan

  variables {
    keys = { EMAIL_API_KEY = {} }
    replicas = {
      us-east-2 = {}
      us-west-2 = {}
    }
  }

  assert {
    condition     = toset([for replica in aws_secretsmanager_secret.this.replica : replica.region]) == toset(["us-east-2", "us-west-2"])
    error_message = "Each region must have a replica."
  }

  assert {
    condition = output.replica_arns == {
      us-east-2 = "arn:aws:secretsmanager:us-east-2:123456789012:secret:orders-AbCdEf"
      us-west-2 = "arn:aws:secretsmanager:us-west-2:123456789012:secret:orders-AbCdEf"
    }
    error_message = "The ARN of a replica only differs in the region."
  }
}

run "rotates_the_keys_written_outside" {
  command = plan

  variables {
    keys     = { SESSION_SECRET = { generated = {} }, EMAIL_API_KEY = {} }
    rotation = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:rotation" } }
  }

  assert {
    condition = (
      aws_secretsmanager_secret_rotation.this[0].rotation_lambda_arn == "arn:aws:lambda:ca-central-1:123456789012:function:rotation" &&
      aws_secretsmanager_secret_rotation.this[0].rotate_immediately == false &&
      aws_secretsmanager_secret_rotation.this[0].rotation_rules[0].schedule_expression == "rate(30 days)" &&
      aws_secretsmanager_secret_rotation.this[0].rotation_rules[0].duration == null
    )
    error_message = "By default, the keys must be replaced each 30 days, and not when the rotation is turned on."
  }

  assert {
    condition = (
      aws_lambda_permission.rotation[0].statement_id == "orders-1c168adb-rotation" &&
      aws_lambda_permission.rotation[0].action == "lambda:InvokeFunction" &&
      aws_lambda_permission.rotation[0].principal == "secretsmanager.amazonaws.com" &&
      aws_lambda_permission.rotation[0].source_arn == "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-AbCdEf" &&
      aws_lambda_permission.rotation[0].function_name == "arn:aws:lambda:ca-central-1:123456789012:function:rotation" &&
      aws_lambda_permission.rotation[0].qualifier == null
    )
    error_message = "Secrets Manager must only call the function for this secret."
  }
}

run "rotates_with_an_alias_and_its_own_schedule" {
  command = plan

  variables {
    rotation = {
      lambda              = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:rotation:live" }
      schedule_expression = "cron(0 8 1 * ? *)"
      duration            = "3h"
      rotate_immediately  = true
    }
  }

  assert {
    condition = (
      aws_secretsmanager_secret_rotation.this[0].rotation_lambda_arn == "arn:aws:lambda:ca-central-1:123456789012:function:rotation:live" &&
      aws_secretsmanager_secret_rotation.this[0].rotate_immediately &&
      aws_secretsmanager_secret_rotation.this[0].rotation_rules[0].schedule_expression == "cron(0 8 1 * ? *)" &&
      aws_secretsmanager_secret_rotation.this[0].rotation_rules[0].duration == "3h"
    )
    error_message = "The rotation must be as it was asked for, also for a secret without keys."
  }

  assert {
    condition = (
      aws_lambda_permission.rotation[0].function_name == "arn:aws:lambda:ca-central-1:123456789012:function:rotation" &&
      aws_lambda_permission.rotation[0].qualifier == "live"
    )
    error_message = "The permission must be of the alias, in the two pieces that AWS gives back."
  }
}

# Out of the real apply: it is for a function whose permission is given elsewhere, such as one of another
# account, which the test role does not reach (security boundary).
run "leaves_the_permission_to_whoever_already_gives_it" {
  command = plan

  variables {
    rotation = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:rotation" }, lambda_permission = false }
  }

  assert {
    condition     = length(aws_lambda_permission.rotation) == 0 && length(aws_secretsmanager_secret_rotation.this) == 1
    error_message = "The rotation must not depend on a permission of the module."
  }
}

# A statement ID takes 100 characters, fewer than the name of a secret, and not every one of its characters.
run "fits_a_long_name_in_the_permission" {
  command = plan

  variables {
    name     = substr(join("/", [for _ in range(52) : "production"]), 0, 512)
    rotation = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:rotation" } }
  }

  assert {
    condition     = can(regex("^production_production[0-9A-Za-z_-]{61}-[0-9a-f]{8}-rotation$", aws_lambda_permission.rotation[0].statement_id))
    error_message = "The ID must have at most 100 characters, with only the ones that Lambda takes."
  }
}

# --- refusals ---

run "refuses_a_name_with_a_space" {
  command = plan

  variables {
    name = "the orders"
  }

  expect_failures = [var.name]
}

run "refuses_a_long_description" {
  command = plan

  variables {
    description = join("", [for _ in range(683) : "xyz"])
  }

  expect_failures = [var.description]
}

run "refuses_a_key_that_is_not_an_environment_variable" {
  command = plan

  variables {
    keys = { "email-api-key" = {} }
  }

  expect_failures = [var.keys]
}

run "refuses_a_key_with_two_sources" {
  command = plan

  variables {
    keys   = { SESSION_SECRET = { generated = {}, given = {} } }
    values = { SESSION_SECRET = "example-value" }
  }

  expect_failures = [var.keys]
}

run "refuses_more_keys_than_the_labels_allow" {
  command = plan

  variables {
    keys = merge(
      { for number in range(5) : "DRAWN_${number}" => { generated = {} } },
      { for number in range(4) : "RECEIVED_${number}" => { given = {} } },
    )
    values = { for number in range(4) : "RECEIVED_${number}" => "example-value" }
  }

  expect_failures = [var.keys]
}

run "refuses_a_short_value" {
  command = plan

  variables {
    keys = { SESSION_SECRET = { generated = { length = 15 } } }
  }

  expect_failures = [var.keys]
}

run "refuses_a_long_value" {
  command = plan

  variables {
    keys = { SESSION_SECRET = { generated = { length = 4097 } } }
  }

  expect_failures = [var.keys]
}

run "refuses_half_a_character" {
  command = plan

  variables {
    keys = { SESSION_SECRET = { generated = { length = 16.5 } } }
  }

  expect_failures = [var.keys]
}

run "refuses_a_letter_among_the_symbols" {
  command = plan

  variables {
    keys = { SESSION_SECRET = { generated = { special_characters = "-_a" } } }
  }

  expect_failures = [var.keys]
}

run "refuses_a_value_for_a_key_without_given" {
  command = plan

  variables {
    keys   = { EMAIL_API_KEY = {} }
    values = { EMAIL_API_KEY = "example-value" }
  }

  expect_failures = [var.values]
}

run "refuses_an_empty_value" {
  command = plan

  variables {
    keys   = { ACCESS_KEY = { given = {} } }
    values = { ACCESS_KEY = "" }
  }

  expect_failures = [var.values]
}

run "refuses_the_name_of_a_kms_key" {
  command = plan

  variables {
    encryption = { kms_key_arn = "alias/orders" }
  }

  expect_failures = [var.encryption]
}

run "refuses_a_short_window" {
  command = plan

  variables {
    recovery_window_in_days = 6
  }

  expect_failures = [var.recovery_window_in_days]
}

run "refuses_a_long_window" {
  command = plan

  variables {
    recovery_window_in_days = 31
  }

  expect_failures = [var.recovery_window_in_days]
}

run "refuses_an_empty_access_policy" {
  command = plan

  variables {
    access_policy = {}
  }

  expect_failures = [var.access_policy]
}

run "refuses_two_sources_of_the_access_policy" {
  command = plan

  variables {
    access_policy = { json = "{}", file = "tests/access-policy.json" }
  }

  expect_failures = [var.access_policy]
}

run "refuses_a_zone_as_a_region" {
  command = plan

  variables {
    replicas = { us-east-2a = {} }
  }

  expect_failures = [var.replicas]
}

run "refuses_a_kms_key_of_another_region" {
  command = plan

  variables {
    replicas = { us-east-2 = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" } }
  }

  expect_failures = [var.replicas]
}

run "refuses_the_name_of_a_function" {
  command = plan

  variables {
    rotation = { lambda = { arn = "rotation" } }
  }

  expect_failures = [var.rotation]
}

# Lambda takes no permission for this qualifier.
run "refuses_the_latest_version_of_a_function" {
  command = plan

  variables {
    rotation = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:rotation:$LATEST" } }
  }

  expect_failures = [var.rotation]
}

run "refuses_a_schedule_in_minutes" {
  command = plan

  variables {
    rotation = {
      lambda              = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:rotation" }
      schedule_expression = "rate(30 minutes)"
    }
  }

  expect_failures = [var.rotation]
}

run "refuses_a_duration_without_its_unit" {
  command = plan

  variables {
    rotation = {
      lambda   = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:rotation" }
      duration = "3"
    }
  }

  expect_failures = [var.rotation]
}

run "refuses_a_rotation_without_keys_from_outside" {
  command = plan

  variables {
    keys     = { SESSION_SECRET = { generated = {} }, ACCESS_KEY = { given = {} } }
    values   = { ACCESS_KEY = "example-value" }
    rotation = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:rotation" } }
  }

  expect_failures = [var.rotation]
}

# A replica did not get the labels of the versions that were written after it existed, and by those labels the
# module keeps each key that Terraform writes.
run "refuses_a_replica_of_a_drawn_key" {
  command = plan

  variables {
    keys     = { SESSION_SECRET = { generated = {} }, EMAIL_API_KEY = {} }
    replicas = { us-east-2 = {} }
  }

  expect_failures = [var.replicas]
}

run "refuses_a_replica_of_a_given_key" {
  command = plan

  variables {
    keys     = { ACCESS_KEY = { given = {} } }
    values   = { ACCESS_KEY = "example-value" }
    replicas = { us-east-2 = {} }
  }

  expect_failures = [var.replicas]
}

# AWS has no version with the label of the key here, so its value was never written.
run "asks_for_a_value_that_has_to_be_written" {
  command = plan

  variables {
    keys = { ACCESS_KEY = { given = {} } }
  }

  expect_failures = [aws_secretsmanager_secret_version.key["ACCESS_KEY"]]
}

run "takes_a_null_value_as_missing" {
  command = plan

  variables {
    keys   = { ACCESS_KEY = { given = {} } }
    values = { ACCESS_KEY = null }
  }

  expect_failures = [aws_secretsmanager_secret_version.key["ACCESS_KEY"]]
}
