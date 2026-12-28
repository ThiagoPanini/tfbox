locals {
  # AWS names the families as "aurora-postgresql17", "aurora-mysql8.4" and "aurora-mysql8.0".
  family = "${var.engine}${local.major_version}"

  # From these versions on, only TLS is accepted already, so there the parameter is only for the opposite. A
  # value that says the default is never registered by AWS, and its apply_method would differ in every plan.
  tls_by_default = tonumber(local.major_version) >= (local.postgresql ? 17 : 8.4)
  parameters = merge(
    var.require_tls == local.tls_by_default ? {} : {
      (local.postgresql ? "rds.force_ssl" : "require_secure_transport") = {
        value        = local.postgresql ? (var.require_tls ? "1" : "0") : (var.require_tls ? "ON" : "OFF")
        apply_method = "immediate"
      }
    },
    var.parameters,
  )
}

# One group, of the cluster, which every instance follows. It is always there, so that a parameter never
# changes which group the cluster has.
resource "aws_rds_cluster_parameter_group" "this" {
  # Without the dot of the family, which AWS refuses in this name.
  name = "${var.name}-${replace(local.family, ".", "-")}"
  # Fixed, because a new description recreates the group, and AWS refuses a second one with the same name.
  description = "Parameters of the Aurora cluster ${var.name}"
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

  # In a major upgrade, the cluster goes to the group of the new version before the previous one is deleted.
  lifecycle {
    create_before_destroy = true
  }
}
