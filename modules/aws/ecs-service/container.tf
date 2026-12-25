locals {
  # The output is unknown while a build is pending, which is what registers a new revision after it.
  image = var.build == null ? var.image : terraform_data.image[0].output

  # A disk that is already writable needs no mount over it.
  tmpfs = var.readonly_root_filesystem ? [
    for path, size in var.writable_paths : { containerPath = path, size = size }
  ] : []

  health_check = var.health_check == null ? null : merge(
    {
      command  = var.health_check.command
      interval = var.health_check.interval
      timeout  = var.health_check.timeout
      retries  = var.health_check.retries
    },
    var.health_check.start_period == null ? {} : { startPeriod = var.health_check.start_period },
  )

  linux_parameters = merge(
    length(local.tmpfs) == 0 ? {} : { tmpfs = local.tmpfs },
    # It removes the processes that each session of ECS Exec leaves behind, as AWS recommends.
    var.enable_execute_command ? { initProcessEnabled = true } : {},
  )

  # An option left out is null here and adds no key to the container: the provider takes an empty
  # list or object in one of these for a change, and recreates the task definition on every plan.
  container_options = {
    command         = length(var.command) == 0 ? null : var.command
    environment     = length(var.environment_variables) == 0 ? null : [for name, value in var.environment_variables : { name = name, value = value }]
    secrets         = length(var.secrets) == 0 ? null : [for name, arn in var.secrets : { name = name, valueFrom = arn }]
    healthCheck     = local.health_check
    stopTimeout     = var.stop_timeout
    linuxParameters = length(local.linux_parameters) == 0 ? null : local.linux_parameters

    # Service Connect refers to a port by its name. It is not the name of the service, which can be
    # longer than the 64 characters of a port name and have capital letters, which it refuses.
    portMappings = var.port == null ? null : [{ name = "main", containerPort = var.port }]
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
