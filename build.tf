locals {
  # The files that count as a change, and not the ones that go into the image.
  source_files = var.build == null ? [] : setsubtract(
    fileset(var.build.source_dir, "**"),
    flatten([for pattern in var.build.exclude_patterns : fileset(var.build.source_dir, pattern)])
  )

  # Everything that decides what is in the image, so the plan knows the tag without Docker or the
  # registry. Another way of computing it would build and deploy again every service that uses build.
  image_tag = var.build == null ? null : sha256(jsonencode({
    files        = { for file in local.source_files : file => filesha256("${var.build.source_dir}/${file}") }
    dockerfile   = { (var.build.dockerfile) = filesha256("${var.build.source_dir}/${var.build.dockerfile}") }
    args         = var.build.args
    architecture = var.cpu_architecture
  }))

  # With the address of the repository, because a new one starts empty and the image has to be sent again.
  built_image = var.build == null ? null : "${aws_ecr_repository.this[0].repository_url}:${local.image_tag}"
}

resource "aws_ecr_repository" "this" {
  count = var.build == null ? 0 : 1

  name                 = var.name
  image_tag_mutability = "IMMUTABLE"

  # The images come from the code, which can build them again.
  force_delete = true

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = var.build.kms_key_arn == null ? "AES256" : "KMS"
    kms_key         = var.build.kms_key_arn
  }

  tags = var.tags
}

resource "aws_ecr_lifecycle_policy" "this" {
  count = var.build == null ? 0 : var.build.keep_images == 0 ? 0 : 1

  repository = aws_ecr_repository.this[0].name

  # By number and not by age, which would delete the only image of a service that does not change.
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last ${var.build.keep_images} images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = var.build.keep_images
      }
      action = { type = "expire" }
    }]
  })
}

# Terraform writes nothing of it to the plan or to the state.
ephemeral "aws_ecr_authorization_token" "this" {
  count = var.build == null ? 0 : 1
}

resource "terraform_data" "image" {
  count = var.build == null ? 0 : 1

  input            = local.built_image
  triggers_replace = local.built_image

  # Terraform hides all that a step with a secret prints. This one has none, so its log is seen.
  provisioner "local-exec" {
    interpreter = ["python3", "${path.module}/image.py", "build"]
    command     = self.input
    environment = {
      SOURCE_DIR   = var.build.source_dir
      DOCKERFILE   = var.build.dockerfile
      BUILD_ARGS   = jsonencode(var.build.args)
      ARCHITECTURE = var.cpu_architecture
    }
  }

  provisioner "local-exec" {
    interpreter = ["python3", "${path.module}/image.py", "push"]
    command     = self.input
    environment = {
      ECR_PASSWORD = ephemeral.aws_ecr_authorization_token.this[0].password
    }
  }
}
