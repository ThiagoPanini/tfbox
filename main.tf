/**
 * Builds a Lambda layer from a list of Python requirements and publishes it.
 *
 * The machine that runs `terraform apply` needs `python3`, 3.9 or later, with
 * pip and access to its package index. Its Python version and its architecture
 * do not have to be the ones of the layer: each runtime gets its own copy of the
 * packages, made for it. Nothing is compiled, so every package must be available
 * as a wheel, and a layer for both architectures only accepts packages without
 * compiled code. If the machine does not run Linux, what a package only requires
 * on Linux is left out.
 *
 * The artifact is written to `.terraform/tfbox-lambda-layer`, in the directory of
 * the root module, and is only read to publish the layer. A plan does not need
 * it.
 *
 * The layer is built and published again only when one of its variables changes.
 * A new release of a package is not a change, so pin the versions. The new
 * version of the layer is published before the previous one is deleted.
 *
 * To build again without a change, replace the artifact, with the option
 * `-replace='module.<name>.terraform_data.artifact'`. Do the same if Terraform
 * built the layer, failed to publish it and now runs on another machine, which
 * does not have the artifact.
 */

locals {
  # Layer versions are immutable. All that publishes a new one must also build
  # it, because the machine may not have the artifact of the previous one.
  build = {
    name                     = var.name
    requirements             = var.requirements
    compatible_runtimes      = var.compatible_runtimes
    compatible_architectures = var.compatible_architectures
    description              = var.description
    license_info             = var.license_info
  }
}

resource "terraform_data" "artifact" {
  # The hash keeps apart layers of the same name, such as in two regions.
  input            = "${path.root}/.terraform/tfbox-lambda-layer/${var.name}-${substr(sha256(jsonencode(local.build)), 0, 16)}.zip"
  triggers_replace = local.build

  provisioner "local-exec" {
    interpreter = ["python3", "${path.module}/build.py"]
    command     = self.input
    environment = { BUILD = jsonencode(self.triggers_replace) }
  }
}

resource "aws_lambda_layer_version" "this" {
  layer_name               = var.name
  description              = var.description
  license_info             = var.license_info
  compatible_runtimes      = var.compatible_runtimes
  compatible_architectures = var.compatible_architectures

  # Unknown while a build is pending, which is what publishes a new version.
  filename = terraform_data.artifact.output

  lifecycle {
    create_before_destroy = true
  }
}
