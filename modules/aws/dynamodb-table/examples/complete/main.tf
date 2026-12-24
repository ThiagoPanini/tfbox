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

  provisioned_capacity = {
    read_units  = 1
    write_units = 1
  }

  stream = {
    view_type = "NEW_AND_OLD_IMAGES"
  }

  tags = {
    example = "complete"
  }
}
