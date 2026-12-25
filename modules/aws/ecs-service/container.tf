locals {
  image = var.image

  # A disk that is already writable needs no mount over it.
  tmpfs = var.readonly_root_filesystem ? [
    for path, size in var.writable_paths : { containerPath = path, size = size }
  ] : []

  # An option left out is null here and adds no key to the container: the provider takes an empty
  # list or object in one of these for a change, and recreates the task definition on every plan.
  container_options = {
    linuxParameters = length(local.tmpfs) == 0 ? null : { tmpfs = local.tmpfs }
  }

  container = merge(
    {
      name  = var.name
      image = local.image

      # Always sent, because absent and false are not the same to the provider.
      readonlyRootFilesystem = var.readonly_root_filesystem

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group = aws_cloudwatch_log_group.this.name
          # Not from the aws_region data source: Terraform puts off reading it when the call has a
          # depends_on with pending changes, and a region unknown in the plan recreates the task definition.
          awslogs-region        = aws_cloudwatch_log_group.this.region
          awslogs-stream-prefix = "ecs"

          # The defaults of AWS, which a setting of the account could change.
          mode            = "non-blocking"
          max-buffer-size = "10m"
        }
      }
    },
    { for key, value in local.container_options : key => value if value != null }
  )
}
