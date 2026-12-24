module "table" {
  source = "../../"

  name          = "${var.name_prefix}basic"
  partition_key = { name = "id" }
}
