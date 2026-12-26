module "table" {
  source = "../../"

  name = "${var.name_prefix}complete"

  partition_key = {
    name = "device_id"
    type = "B"
  }

  sort_key = {
    name = "read_at"
    type = "N"
  }

  on_demand_limits = {
    read_units  = 100
    write_units = 50
  }

  table_class = "STANDARD_INFREQUENT_ACCESS"

  global_secondary_indexes = {
    by_place = {
      partition_keys     = [{ name = "country" }, { name = "city" }]
      sort_keys          = [{ name = "status" }, { name = "read_at", type = "N" }]
      projection_type    = "INCLUDE"
      non_key_attributes = ["temperature"]
      on_demand_limits   = { read_units = 200, write_units = 100 }
    }
    by_status = {
      partition_keys = [{ name = "status" }]
    }
  }

  stream = {
    view_type = "NEW_AND_OLD_IMAGES"
  }

  ttl = {
    attribute_name = "expires_at"
  }

  point_in_time_recovery = {
    recovery_period_in_days = 7
  }

  encryption = {}

  access_policy = {
    json = data.aws_iam_policy_document.no_scan.json
  }

  contributor_insights = {}

  tags = {
    example = "complete"
  }
}

data "aws_iam_policy_document" "no_scan" {
  statement {
    effect    = "Deny"
    actions   = ["dynamodb:Scan"]
    resources = [module.table.arn]

    principals {
      type        = "*"
      identifiers = ["*"]
    }
  }
}

# A table that can be created again from another source, so it goes without the protections.
module "provisioned_table" {
  source = "../../"

  name          = "${var.name_prefix}provisioned"
  partition_key = { name = "id" }

  provisioned_capacity = {
    read_units  = 1
    write_units = 1
  }

  global_secondary_indexes = {
    by_email = {
      partition_keys       = [{ name = "email" }]
      projection_type      = "KEYS_ONLY"
      provisioned_capacity = { read_units = 1, write_units = 1 }
    }
  }

  ttl = {
    attribute_name = "expires_at"
    enabled        = false
  }

  deletion_protection    = false
  point_in_time_recovery = { enabled = false }
}
