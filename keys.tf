locals {
  # The keys that Terraform writes, each one with a number that changes when its value has to be written
  # again. Changing how the number is made would draw every key of every secret again.
  written = {
    for key, source in var.keys : key => parseint(substr(sha256(
      source.generated == null ? "given/${source.given.version}" :
      "generated/${source.generated.length}/${source.generated.special_characters}/${source.generated.version}"
    ), 0, 7), 16)
    if source.generated != null || source.given != null
  }

  # What goes in the version of each one. The provider does not write an empty text: it stands for a value
  # that this plan does not need.
  texts = {
    for key in keys(local.written) : key =>
    var.keys[key].generated != null ? jsonencode({ (key) = ephemeral.random_password.this[key].result }) :
    lookup(var.values, key, null) == null ? "" : jsonencode({ (key) = var.values[key] })
  }

  # Terraform leaves to the apply a data source that names a resource with changes. By way of this value, the
  # plan still finds a value that is missing when the tags of the secret change too.
  secret_id = aws_secretsmanager_secret.this.arn
  labels = flatten([
    for secret in data.aws_secretsmanager_secret_versions.this : [
      # The provider has null, and not an empty list, for a secret without versions.
      for version in coalesce(secret.versions, []) : version.version_stages
    ]
  ])
}

# Has the labels of the versions, and no value.
data "aws_secretsmanager_secret_versions" "this" {
  count = length([for source in values(var.keys) : source if source.given != null]) == 0 ? 0 : 1

  secret_id = local.secret_id
}

# AWS makes the first version of a secret the current one. This one, without any key, takes that place, so
# that no key of Terraform does, and loses it to the first version written outside.
resource "aws_secretsmanager_secret_version" "initial" {
  count = length(var.keys) == 0 ? 0 : 1

  secret_id                = aws_secretsmanager_secret.this.id
  secret_string_wo         = "{}"
  secret_string_wo_version = 1
  # With a label of its own, AWS never deletes it. Terraform would write it again as the current one.
  version_stages = ["initial"]

  lifecycle {
    ignore_changes = [version_stages]
  }
}

ephemeral "random_password" "this" {
  for_each = { for key, source in var.keys : key => source.generated if source.generated != null }

  length           = each.value.length
  min_lower        = 1
  min_upper        = 1
  min_numeric      = 1
  min_special      = each.value.special_characters == "" ? 0 : 1
  special          = each.value.special_characters != ""
  override_special = each.value.special_characters == "" ? null : each.value.special_characters
}

resource "aws_secretsmanager_secret_version" "key" {
  for_each = local.written

  secret_id                = aws_secretsmanager_secret_version.initial[0].secret_id
  secret_string_wo         = local.texts[each.key]
  secret_string_wo_version = each.value
  # Never AWSCURRENT, which belongs to the keys written outside.
  version_stages = ["${each.key}-${each.value}"]

  lifecycle {
    # The old value keeps its label until the new one is there.
    create_before_destroy = true

    precondition {
      condition = (
        var.keys[each.key].generated != null || lookup(var.values, each.key, null) != null ||
        contains(local.labels, "${each.key}-${each.value}")
      )
      error_message = "The value of ${each.key} has to be written: pass it in values, in this plan and in its apply."
    }
  }
}
