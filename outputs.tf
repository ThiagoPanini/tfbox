output "name" {
  description = "Identifier of the cluster, which is the `DBClusterIdentifier` dimension of its CloudWatch metrics."
  value       = aws_rds_cluster.this.cluster_identifier
}

output "arn" {
  description = "ARN of the cluster."
  value       = aws_rds_cluster.this.arn
}

output "resource_id" {
  description = "Resource ID of the cluster, `cluster-…`, which an `rds-db:connect` policy takes."
  value       = aws_rds_cluster.this.cluster_resource_id
}

output "engine_version_actual" {
  description = "Version that the cluster is running, such as `17.12`."
  value       = aws_rds_cluster.this.engine_version_actual
}

output "address" {
  description = "Address that writes, of the cluster. Who receives it waits for the security group rules and the instances, so a service does not start before it can reach a database."
  value       = aws_rds_cluster.this.endpoint

  depends_on = [
    aws_rds_cluster_instance.this, aws_vpc_security_group_ingress_rule.client_group, aws_vpc_security_group_egress_rule.client_group,
    aws_vpc_security_group_ingress_rule.client_range,
  ]
}

output "reader_address" {
  description = "Address that reads, spread over the readers of the cluster. With one instance only, it points to it, which takes writes. It waits for the security group rules and the instances, as `address` does."
  value       = aws_rds_cluster.this.reader_endpoint

  depends_on = [
    aws_rds_cluster_instance.this, aws_vpc_security_group_ingress_rule.client_group, aws_vpc_security_group_egress_rule.client_group,
    aws_vpc_security_group_ingress_rule.client_range,
  ]
}

output "database_name" {
  description = "First database, as `database_name`, or null without it."
  value       = var.database_name
}

output "username" {
  description = "Main user of the database."
  value       = aws_rds_cluster.this.master_username
}

output "secret_arn" {
  description = "ARN of the secret of the database: the one of the module, or the one of RDS with `password.managed_by_rds`. Who reads it needs `secretsmanager:GetSecretValue` on it."
  value       = local.managed_password ? aws_rds_cluster.this.master_user_secret[0].secret_arn : aws_secretsmanager_secret_version.connection[0].secret_arn
}

output "password_version_id" {
  description = "Version of the secret that holds the password, which in a replica is the one of the source. Null with `password.managed_by_rds`."
  value       = local.replica ? var.replica_of.password_version_id : one(aws_secretsmanager_secret_version.password[*].version_id)
}

output "ecs_secrets" {
  description = "References to the keys of the secret, ready for the `secrets` of the `ecs-service` module: `username`, `password` and each connection string. They carry the version of the secret, so a new password replaces the tasks in the same apply, except with `password.managed_by_rds`, where the references have none and RDS changes the password by itself."
  value = local.managed_password ? {
    for key in ["username", "password"] : key => "${aws_rds_cluster.this.master_user_secret[0].secret_arn}:${key}::"
    } : {
    for key in concat(["username", "password"], keys(var.connection_strings)) : key => "${aws_secretsmanager_secret.this[0].arn}:${key}::${aws_secretsmanager_secret_version.connection[0].version_id}"
  }

  # Who reads them connects: the instances and the rules that let them in come first.
  depends_on = [
    aws_rds_cluster_instance.this, aws_vpc_security_group_ingress_rule.client_group, aws_vpc_security_group_egress_rule.client_group,
    aws_vpc_security_group_ingress_rule.client_range,
  ]
}

output "engine" {
  description = "Engine of the cluster."
  value       = var.engine
}

output "engine_version" {
  description = "Major version of the engine, such as `17` or `8.4`."
  value       = local.major_version
}

output "port" {
  description = "Port of the database."
  value       = local.port
}

output "instances" {
  description = "Instances of the cluster, by the key of each one in `instances`: `name`, which is the `DBInstanceIdentifier` dimension of its CloudWatch metrics, `arn`, `address` and `availability_zone`."
  value = {
    for key, instance in aws_rds_cluster_instance.this : key => {
      name              = instance.identifier
      arn               = instance.arn
      address           = instance.endpoint
      availability_zone = instance.availability_zone
    }
  }
}

output "security_group_id" {
  description = "ID of the security group of the database, or null without `security_group`."
  value       = one(aws_security_group.this[*].id)
}

output "log_group_names" {
  description = "Names of the log groups of the engine."
  value       = [for group in aws_cloudwatch_log_group.this : group.name]
}
