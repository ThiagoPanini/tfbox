module "secret" {
  source = "../../"

  name = "${var.name_prefix}basic"

  keys = {
    SESSION_SECRET = { generated = {} }
    EMAIL_API_KEY  = {}
  }
}
