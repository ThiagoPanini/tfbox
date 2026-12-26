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

  stream = {
    view_type = "NEW_AND_OLD_IMAGES"
  }

  point_in_time_recovery = {
    recovery_period_in_days = 7
  }

  tags = {
    example = "complete"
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

  deletion_protection    = false
  point_in_time_recovery = { enabled = false }
}
