# What AWS answers about a new bucket, without a namespace asked for.
mock_provider "aws" {
  mock_resource "aws_s3_bucket" {
    defaults = {
      arn                         = "arn:aws:s3:::photos"
      bucket_namespace            = "global"
      bucket_regional_domain_name = "photos.s3.ca-central-1.amazonaws.com"
    }
    override_during = plan
  }
}

variables {
  name = "photos"
}

run "creates_a_private_bucket_by_default" {
  command = plan

  assert {
    condition     = aws_s3_bucket.this.bucket == "photos" && aws_s3_bucket.this.bucket_namespace == "global" && !aws_s3_bucket.this.force_destroy
    error_message = "The default must be a bucket with the given name, which is not deleted with objects in it."
  }

  assert {
    condition = (
      aws_s3_bucket_public_access_block.this.block_public_acls &&
      aws_s3_bucket_public_access_block.this.block_public_policy &&
      aws_s3_bucket_public_access_block.this.ignore_public_acls &&
      aws_s3_bucket_public_access_block.this.restrict_public_buckets
    )
    error_message = "The four blocks of public access must be on."
  }

  assert {
    condition     = aws_s3_bucket_public_access_block.this.skip_destroy
    error_message = "The block of public access must stay on a bucket that AWS refuses to delete."
  }

  assert {
    condition     = aws_s3_bucket_ownership_controls.this.rule[0].object_ownership == "BucketOwnerEnforced"
    error_message = "ACLs must be off, with every object owned by the account of the bucket."
  }

  assert {
    condition     = aws_s3_bucket_versioning.this[0].versioning_configuration[0].status == "Enabled"
    error_message = "Versioning must be on by default."
  }
}

run "returns_the_bucket" {
  command = plan

  assert {
    condition = (
      output.name == "photos" &&
      output.arn == "arn:aws:s3:::photos" &&
      output.bucket_regional_domain_name == "photos.s3.ca-central-1.amazonaws.com" &&
      output.ready == { name = "photos", arn = "arn:aws:s3:::photos" }
    )
    error_message = "The outputs must describe the bucket."
  }
}

# Trivy does not tell a bucket that only has SSE-S3 from one that was left without a choice.
run "encrypts_with_sse_s3_by_default" {
  command = plan

  assert {
    condition = one([
      for rule in aws_s3_bucket_server_side_encryption_configuration.this.rule : (
        rule.apply_server_side_encryption_by_default[0].sse_algorithm == "AES256" &&
        !rule.bucket_key_enabled
      )
    ])
    error_message = "The default must be encryption with the keys managed by S3."
  }

  assert {
    condition = one([
      for rule in aws_s3_bucket_server_side_encryption_configuration.this.rule : rule.blocked_encryption_types == tolist(["SSE-C"])
    ])
    error_message = "Objects encrypted with a key that only the client has must be refused."
  }
}

# Out of the real apply: it needs a KMS key, which the test role cannot create (security boundary).
run "encrypts_with_a_kms_key" {
  command = plan

  variables {
    encryption = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" }
  }

  assert {
    condition = one([
      for rule in aws_s3_bucket_server_side_encryption_configuration.this.rule : (
        rule.apply_server_side_encryption_by_default[0].sse_algorithm == "aws:kms" &&
        rule.apply_server_side_encryption_by_default[0].kms_master_key_id == "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" &&
        rule.bucket_key_enabled &&
        rule.blocked_encryption_types == tolist(["SSE-C"])
      )
    ])
    error_message = "The bucket must use the given key, with a Bucket Key, and still refuse SSE-C."
  }
}

# Out of the real apply for the same reason: a Bucket Key only exists with a KMS key.
run "turns_the_bucket_key_off_only_on_request" {
  command = plan

  variables {
    encryption = {
      kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555"
      bucket_key  = false
    }
  }

  assert {
    condition     = one([for rule in aws_s3_bucket_server_side_encryption_configuration.this.rule : !rule.bucket_key_enabled])
    error_message = "The bucket must not have a Bucket Key when encryption.bucket_key is false."
  }
}

run "takes_a_name_of_the_account" {
  command = plan

  variables {
    name = "photos-123456789012-ca-central-1-an"
  }

  assert {
    condition     = aws_s3_bucket.this.bucket == "photos-123456789012-ca-central-1-an" && aws_s3_bucket.this.bucket_namespace == "account-regional"
    error_message = "A name that ends with the account, the region and -an must be created in the namespace of the account, as it is written."
  }
}

run "takes_a_name_of_the_account_in_a_region_of_four_parts" {
  command = plan

  variables {
    name = "photos-123456789012-us-gov-west-1-an"
  }

  assert {
    condition     = aws_s3_bucket.this.bucket_namespace == "account-regional"
    error_message = "The region in the name may have more than three parts."
  }
}

run "takes_an_ordinary_name_that_looks_like_one_of_the_account" {
  command = plan

  variables {
    name = "photos-123456789012-ca-central-1"
  }

  assert {
    condition     = aws_s3_bucket.this.bucket_namespace == "global"
    error_message = "Without -an at the end, the name is an ordinary one."
  }
}

run "takes_a_null_as_the_default" {
  command = plan

  variables {
    force_destroy = null
    encryption    = null
    versioning    = null
    tags          = null
  }

  assert {
    condition = (
      !aws_s3_bucket.this.force_destroy &&
      one([for rule in aws_s3_bucket_server_side_encryption_configuration.this.rule : rule.apply_server_side_encryption_by_default[0].sse_algorithm == "AES256"]) &&
      length(aws_s3_bucket_versioning.this) == 1
    )
    error_message = "A null from who passes variables on must mean the default of the module."
  }
}

run "takes_a_null_attribute_as_the_default" {
  command = plan

  variables {
    encryption = {
      kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555"
      bucket_key  = null
    }
    versioning = { enabled = null }
  }

  assert {
    condition = (
      one([for rule in aws_s3_bucket_server_side_encryption_configuration.this.rule : rule.bucket_key_enabled]) &&
      length(aws_s3_bucket_versioning.this) == 1
    )
    error_message = "A null attribute must mean the default of the module."
  }
}

# And not one with the status Disabled, which stops the plan that turns versioning off.
run "has_no_versioning_configuration_without_versioning" {
  command = plan

  variables {
    versioning = { enabled = false }
  }

  assert {
    condition     = length(aws_s3_bucket_versioning.this) == 0
    error_message = "No versioning configuration is expected with versioning off."
  }
}

run "deletes_a_bucket_with_objects_only_on_request" {
  command = plan

  variables {
    force_destroy = true
    tags          = { team = "photos" }
  }

  assert {
    condition     = aws_s3_bucket.this.force_destroy && aws_s3_bucket.this.tags == tomap({ team = "photos" })
    error_message = "The bucket must have the given force_destroy and tags."
  }
}

run "refuses_a_name_with_a_character_that_s3_does_not_take" {
  command = plan

  variables {
    name = "Photos"
  }

  expect_failures = [var.name]
}

run "refuses_a_name_that_is_an_ip_address" {
  command = plan

  variables {
    name = "192.0.2.10"
  }

  expect_failures = [var.name]
}

run "refuses_a_name_with_two_dots_in_a_row" {
  command = plan

  variables {
    name = "photos..example"
  }

  expect_failures = [var.name]
}

run "refuses_a_reserved_prefix_in_the_name" {
  command = plan

  variables {
    name = "xn--photos"
  }

  expect_failures = [var.name]
}

run "refuses_a_reserved_suffix_in_the_name" {
  command = plan

  variables {
    name = "photos-s3alias"
  }

  expect_failures = [var.name]
}

run "refuses_a_name_that_ends_with_an_and_is_not_of_the_account" {
  command = plan

  variables {
    name = "photos-ca-central-1-an"
  }

  expect_failures = [var.name]
}

run "refuses_a_kms_key_that_is_not_an_arn" {
  command = plan

  variables {
    encryption = { kms_key_arn = "alias/photos" }
  }

  expect_failures = [var.encryption]
}
