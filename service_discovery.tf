# What calls the service without a load balancer finds the tasks here: ECS registers each one that
# starts and takes out the ones that stop.
resource "aws_service_discovery_service" "this" {
  count = var.service_discovery == null ? 0 : 1

  name = var.name

  dns_config {
    namespace_id   = var.service_discovery.namespace_id
    routing_policy = "MULTIVALUE"

    # An SRV record has the port along with the address, so that a caller needs no other source of it.
    dns_records {
      type = "SRV"
      ttl  = 10
    }
  }

  # ECS reports the health of each task. AWS always sets the threshold to 1, and the provider marks it
  # as deprecated, which every plan warns about. It has to stay: without it, the provider plans to
  # recreate the Cloud Map service on every plan.
  health_check_custom_config {
    failure_threshold = 1
  }

  # AWS does not delete a Cloud Map service that still has instances.
  force_destroy = true

  tags = var.tags

  # ECS must be registering in the new one before the previous one is deleted.
  lifecycle {
    create_before_destroy = true
  }
}
