locals {
  # AWS names the families as "postgres17", "mysql8.4", "sqlserver-se-16.0", "oracle-se2-19" and "db2-se-12.1".
  family = "${local.engine}${contains(["postgres", "mysql", "mariadb"], local.product) ? "" : "-"}${replace(local.major_version, ".00", ".0")}"

  # The newest versions of these engines only accept TLS already, so there the parameter is only for the opposite.
  tls_by_default = (
    local.product == "postgres" ? tonumber(local.major_version) >= 15 :
    local.product == "mysql" ? tonumber(split(".", local.major_version)[0]) >= 9 :
    local.product == "mariadb" ? tonumber(format("%d%02d", split(".", local.major_version)...)) >= 1108 : false
  )
  tls_parameter = lookup({
    postgres  = { name = "rds.force_ssl", apply_method = "immediate" }
    mysql     = { name = "require_secure_transport", apply_method = "immediate" }
    mariadb   = { name = "require_secure_transport", apply_method = "immediate" }
    sqlserver = { name = "rds.force_ssl", apply_method = "pending-reboot" }
  }, local.product, null)
  parameters = merge(
    local.tls_parameter == null || var.require_tls == local.tls_by_default ? {} : {
      (local.tls_parameter.name) = { value = var.require_tls ? "1" : "0", apply_method = local.tls_parameter.apply_method }
    },
    var.parameters,
  )
}

# Always there, even without parameters: AWS only takes a group from an instance by giving it another one.
resource "aws_db_parameter_group" "this" {
  # Without the dots of the family, which AWS refuses in this name.
  name = "${var.name}-${replace(local.family, ".", "-")}"
  # Fixed, because a new description recreates the group, and AWS refuses a second one with the same name.
  description = "Parameters of the RDS instance ${var.name}"
  family      = local.family

  dynamic "parameter" {
    for_each = local.parameters

    content {
      name         = parameter.key
      value        = parameter.value.value
      apply_method = parameter.value.apply_method
    }
  }

  tags = var.tags

  # In a major upgrade, the instance goes to the group of the new version before the previous one is deleted.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_db_option_group" "this" {
  count = var.options == null ? 0 : 1

  # With a suffix of its own, because the group stays behind when a snapshot needs it.
  name_prefix = "${var.name}-${replace(local.major_version, ".", "-")}-"
  # Fixed, because a new description recreates the group, and AWS refuses to delete the one that a snapshot uses.
  option_group_description = "Options of the RDS instance ${var.name}"
  engine_name              = local.engine
  major_engine_version     = local.major_version
  # AWS refuses to delete a group that a snapshot uses, and the final snapshot is one. A replica takes none.
  skip_destroy = var.final_snapshot && !local.replica

  dynamic "option" {
    for_each = var.options

    content {
      option_name                    = option.key
      version                        = option.value.version
      port                           = option.value.port
      vpc_security_group_memberships = option.value.security_group_ids

      dynamic "option_settings" {
        for_each = option.value.settings

        content {
          name  = option_settings.key
          value = option_settings.value
        }
      }
    }
  }

  tags = var.tags

  lifecycle {
    create_before_destroy = true
  }
}
