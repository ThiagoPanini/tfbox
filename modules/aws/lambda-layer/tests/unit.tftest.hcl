mock_provider "aws" {}

variables {
  name                = "orders"
  requirements        = ["idna==3.22"]
  compatible_runtimes = ["python3.13"]
}

run "publishes_a_layer_for_x86_64_by_default" {
  command = plan

  assert {
    condition = (
      aws_lambda_layer_version.this.layer_name == "orders" &&
      aws_lambda_layer_version.this.compatible_runtimes == toset(["python3.13"]) &&
      aws_lambda_layer_version.this.compatible_architectures == toset(["x86_64"])
    )
    error_message = "The default must be an x86_64 layer with the given name and runtimes."
  }

  assert {
    condition = (
      aws_lambda_layer_version.this.description == "" &&
      aws_lambda_layer_version.this.license_info == ""
    )
    error_message = "No description and no license are expected by default."
  }
}

run "applies_the_layer_settings" {
  command = plan

  variables {
    compatible_runtimes      = ["python3.12", "python3.13"]
    compatible_architectures = ["arm64", "x86_64"]
    description              = join("", [for _ in range(256) : "x"])
    license_info             = join("", [for _ in range(512) : "x"])
  }

  assert {
    condition = (
      aws_lambda_layer_version.this.compatible_runtimes == toset(["python3.12", "python3.13"]) &&
      aws_lambda_layer_version.this.compatible_architectures == toset(["arm64", "x86_64"])
    )
    error_message = "The layer must be compatible with every given runtime and architecture."
  }

  assert {
    condition = (
      length(aws_lambda_layer_version.this.description) == 256 &&
      length(aws_lambda_layer_version.this.license_info) == 512
    )
    error_message = "The layer must accept the longest description and license Lambda allows."
  }
}

run "publishes_the_artifact_it_builds" {
  command = plan

  override_resource {
    target          = terraform_data.artifact
    override_during = plan
    values          = { output = "built.zip" }
  }

  assert {
    condition     = aws_lambda_layer_version.this.filename == "built.zip"
    error_message = "The layer must take the output of the build, which only a new build changes."
  }
}

run "builds_inside_the_directory_terraform_reserves" {
  command = plan

  assert {
    condition     = can(regex("^\\./\\.terraform/tfbox-lambda-layer/orders-[0-9a-f]{16}\\.zip$", terraform_data.artifact.input))
    error_message = "The artifact must stay in .terraform, under a path that is the same in every machine."
  }
}

# Lambda layers are immutable: any change publishes a version, which needs the
# artifact, and this machine may not have the last one.
run "builds_again_when_anything_in_the_layer_changes" {
  command = plan

  variables {
    requirements             = ["markupsafe==3.0.4", "idna==3.22"]
    compatible_runtimes      = ["python3.13", "python3.12"]
    compatible_architectures = ["arm64"]
    description              = "Orders"
    license_info             = "MIT"
  }

  assert {
    condition = jsondecode(jsonencode(terraform_data.artifact.triggers_replace)) == {
      name                     = "orders"
      requirements             = ["idna==3.22", "markupsafe==3.0.4"]
      compatible_runtimes      = ["python3.12", "python3.13"]
      compatible_architectures = ["arm64"]
      description              = "Orders"
      license_info             = "MIT"
    }
    error_message = "Every setting must trigger the build, whatever the order of its values."
  }
}

run "returns_the_arn_with_the_version" {
  command = plan

  override_resource {
    target          = aws_lambda_layer_version.this
    override_during = plan
    values = {
      arn       = "arn:aws:lambda:ca-central-1:123456789012:layer:orders:7"
      layer_arn = "arn:aws:lambda:ca-central-1:123456789012:layer:orders"
    }
  }

  assert {
    condition     = output.arn == "arn:aws:lambda:ca-central-1:123456789012:layer:orders:7"
    error_message = "A function only accepts the ARN of a layer version."
  }
}

run "rejects_a_name_with_other_characters" {
  command = plan

  variables {
    name = "orders.layer"
  }

  expect_failures = [var.name]
}

run "rejects_a_name_of_more_than_140_characters" {
  command = plan

  variables {
    name = join("", [for _ in range(141) : "x"])
  }

  expect_failures = [var.name]
}

run "rejects_a_layer_without_requirements" {
  command = plan

  variables {
    requirements = ["", "# idna==3.22"]
  }

  expect_failures = [var.requirements]
}

run "rejects_a_layer_without_runtimes" {
  command = plan

  variables {
    compatible_runtimes = []
  }

  expect_failures = [var.compatible_runtimes]
}

run "rejects_a_runtime_of_another_language" {
  command = plan

  variables {
    compatible_runtimes = ["python3.13", "nodejs24.x"]
  }

  expect_failures = [var.compatible_runtimes]
}

run "rejects_a_layer_without_architectures" {
  command = plan

  variables {
    compatible_architectures = []
  }

  expect_failures = [var.compatible_architectures]
}

run "rejects_an_unknown_architecture" {
  command = plan

  variables {
    compatible_architectures = ["aarch64"]
  }

  expect_failures = [var.compatible_architectures]
}

run "rejects_a_description_that_is_too_long" {
  command = plan

  variables {
    description = join("", [for _ in range(257) : "x"])
  }

  expect_failures = [var.description]
}

run "rejects_a_license_that_is_too_long" {
  command = plan

  variables {
    license_info = join("", [for _ in range(513) : "x"])
  }

  expect_failures = [var.license_info]
}
