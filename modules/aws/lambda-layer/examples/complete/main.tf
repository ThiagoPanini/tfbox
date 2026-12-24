module "layer" {
  source = "../../"

  name                     = "${var.name_prefix}complete"
  description              = "Text escaping with compiled code, in the build of each runtime."
  license_info             = "BSD-3-Clause"
  requirements             = ["markupsafe==3.0.4"]
  compatible_runtimes      = ["python3.12", "python3.13"]
  compatible_architectures = ["arm64"]
}
