mock_provider "aws" {}

# A mocked provider only makes these up during the apply, and the container needs the region.
override_resource {
  target          = aws_cloudwatch_log_group.this
  override_during = plan
  values          = { arn = "arn:aws:logs:ca-central-1:123456789012:log-group:/ecs/orders", region = "ca-central-1" }
}

override_resource {
  target          = aws_ecr_repository.this
  override_during = plan
  values = {
    arn            = "arn:aws:ecr:ca-central-1:123456789012:repository/orders"
    repository_url = "123456789012.dkr.ecr.ca-central-1.amazonaws.com/orders"
  }
}

variables {
  name               = "orders"
  cluster_arn        = "arn:aws:ecs:ca-central-1:123456789012:cluster/main"
  subnet_ids         = ["subnet-a", "subnet-b"]
  execution_role_arn = "arn:aws:iam::123456789012:role/orders-execution"
  image              = "public.ecr.aws/docker/library/busybox:1.37"
  security_group_ids = ["sg-orders"]
}

run "runs_a_ready_image_without_a_repository_or_a_build" {
  command = plan

  assert {
    condition = (
      length(aws_ecr_repository.this) == 0 &&
      length(aws_ecr_lifecycle_policy.this) == 0 &&
      length(terraform_data.image) == 0
    )
    error_message = "A ready image must need neither a repository nor Docker."
  }

  assert {
    condition     = output.repository_url == null && output.repository_arn == null
    error_message = "The outputs of the repository must be null without one."
  }
}

run "creates_a_private_repository_for_the_image_it_builds" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source" }
  }

  assert {
    condition = (
      aws_ecr_repository.this[0].name == "orders" &&
      aws_ecr_repository.this[0].image_tag_mutability == "IMMUTABLE" &&
      one(aws_ecr_repository.this[0].image_scanning_configuration).scan_on_push &&
      one(aws_ecr_repository.this[0].encryption_configuration).encryption_type == "AES256"
    )
    error_message = "The repository must have the name of the service, tags that never change, a scan of each image and encryption."
  }

  assert {
    condition     = aws_ecr_repository.this[0].force_delete
    error_message = "The repository must go away with the service, whatever is in it."
  }

  assert {
    condition = jsondecode(aws_ecr_lifecycle_policy.this[0].policy).rules == [{
      rulePriority = 1
      description  = "Keep the last 10 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 10 }
      action       = { type = "expire" }
    }]
    error_message = "The repository must keep the last 10 images: a rule by age would delete the only one of a stable service."
  }

  assert {
    condition = (
      output.repository_url == "123456789012.dkr.ecr.ca-central-1.amazonaws.com/orders" &&
      output.repository_arn == "arn:aws:ecr:ca-central-1:123456789012:repository/orders"
    )
    error_message = "The outputs must identify the repository."
  }
}

# Written out, because another way of computing it would build and deploy again
# every service that uses build. The next runs compare their tag with this one.
run "tags_the_image_with_the_hash_of_what_it_is_built_from" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source" }
  }

  assert {
    condition     = endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "The tag must be the same in every machine and in every version of the module."
  }
}

run "does_not_build_again_for_the_files_it_excludes" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source-with-leftovers" }
  }

  assert {
    condition     = endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "What editors, git and Python leave in the directory must not be a change."
  }
}

run "counts_only_the_files_the_caller_does_not_exclude" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source-with-leftovers", exclude_patterns = [] }
  }

  assert {
    condition     = !endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "A list given by the caller must replace the default one, and here every file counts."
  }
}

run "builds_again_when_a_file_changes" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source-changed" }
  }

  assert {
    condition     = !endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "The tag must change with the content of a file."
  }
}

run "builds_again_when_it_takes_another_dockerfile" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", dockerfile = "main.py" }
  }

  assert {
    condition     = !endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "The tag must change with the Dockerfile."
  }
}

run "builds_again_when_an_argument_changes" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", args = { VERSION = "2" } }
  }

  assert {
    condition     = !endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "The tag must change with the build arguments."
  }
}

run "builds_again_when_the_architecture_changes" {
  command = plan

  variables {
    image            = null
    build            = { source_dir = "tests/source" }
    cpu_architecture = "ARM64"
  }

  assert {
    condition     = !endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "The tag must change with the architecture the image is built for."
  }
}

run "runs_the_image_it_builds" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source" }
  }

  override_resource {
    target          = terraform_data.image
    override_during = plan
    values          = { output = "the image that was sent" }
  }

  assert {
    condition = (
      jsondecode(aws_ecs_task_definition.this.container_definitions)[0].image == "the image that was sent" &&
      output.image == "the image that was sent"
    )
    error_message = "The container must take the output of the build, which only a new build changes, and only after it."
  }
}

run "keeps_every_image_only_on_request" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", keep_images = 0 }
  }

  assert {
    condition     = length(aws_ecr_repository.this) == 1 && length(aws_ecr_lifecycle_policy.this) == 0
    error_message = "No image may ever be deleted from the repository."
  }
}

# Out of the real apply for being a security boundary: the test role cannot create a key.
run "encrypts_the_repository_with_the_given_key" {
  command = plan

  variables {
    image = null
    build = {
      source_dir  = "tests/source"
      kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/0f1e2d3c"
    }
  }

  assert {
    condition = one(aws_ecr_repository.this[0].encryption_configuration) == {
      encryption_type = "KMS"
      kms_key         = "arn:aws:kms:ca-central-1:123456789012:key/0f1e2d3c"
    }
    error_message = "The images must be encrypted with the key."
  }
}

run "rejects_a_name_ecr_does_not_accept_when_it_builds" {
  command = plan

  variables {
    name  = "Orders"
    image = null
    build = { source_dir = "tests/source" }
  }

  expect_failures = [var.name]
}

run "rejects_a_name_too_short_for_ecr_when_it_builds" {
  command = plan

  variables {
    name  = "o"
    image = null
    build = { source_dir = "tests/source" }
  }

  expect_failures = [var.name]
}

run "rejects_a_service_without_an_image" {
  command = plan

  variables {
    image = null
  }

  expect_failures = [var.image]
}

run "rejects_an_image_next_to_a_build" {
  command = plan

  variables {
    build = { source_dir = "tests/source" }
  }

  expect_failures = [var.image]
}

run "rejects_an_empty_image" {
  command = plan

  variables {
    image = ""
  }

  expect_failures = [var.image]
}

run "rejects_a_directory_without_the_dockerfile" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", dockerfile = "docker/Dockerfile" }
  }

  expect_failures = [var.build]
}

run "rejects_a_build_argument_without_a_value" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", args = { VERSION = null } }
  }

  expect_failures = [var.build]
}

run "rejects_a_fraction_of_images_to_keep" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", keep_images = 1.5 }
  }

  expect_failures = [var.build]
}

run "rejects_a_negative_number_of_images_to_keep" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", keep_images = -1 }
  }

  expect_failures = [var.build]
}

run "rejects_an_alias_of_the_key_of_the_repository" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:alias/orders" }
  }

  expect_failures = [var.build]
}
