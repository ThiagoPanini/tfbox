module "layer" {
  source = "../../"

  name                = "${var.name_prefix}basic"
  requirements        = ["idna==3.22"]
  compatible_runtimes = ["python3.13"]
}
