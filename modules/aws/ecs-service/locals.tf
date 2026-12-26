locals {
  # The output is unknown while a build is pending, which is what registers a new revision after it.
  image = var.build == null ? var.image : terraform_data.image[0].output
}
