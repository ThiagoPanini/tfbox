output "name" {
  description = "Identifier of the database, which is the `DBInstanceIdentifier` dimension of its CloudWatch metrics."
  value       = aws_db_instance.this.identifier
}

output "arn" {
  description = "ARN of the database."
  value       = aws_db_instance.this.arn
}

output "resource_id" {
  description = "Resource ID of the database, which an `rds-db:connect` policy takes."
  value       = aws_db_instance.this.resource_id
}

output "engine" {
  description = "Engine of the database."
  value       = local.engine
}

output "engine_version" {
  description = "Major version of the engine, such as `17` or `8.4`."
  value       = local.major_version
}

output "engine_version_actual" {
  description = "Version that the database is running, such as `17.6`."
  value       = aws_db_instance.this.engine_version_actual
}

output "address" {
  description = "Address of the database. Who receives it waits for the security group rules, so a service does not start before it can reach the database."
  value       = aws_db_instance.this.address

  depends_on = [aws_vpc_security_group_ingress_rule.client_group, aws_vpc_security_group_egress_rule.client_group, aws_vpc_security_group_ingress_rule.client_range]
}

output "port" {
  description = "Port of the database."
  value       = local.port
}

output "database_name" {
  description = "First database, or null when none was created."
  value       = local.database_name
}

output "username" {
  description = "Main user of the database."
  value       = aws_db_instance.this.username
}

output "storage" {
  description = "Disk of the database, as `storage`, which a replica takes from the primary."
  value       = local.storage
}

output "secret_arn" {
  description = "ARN of the secret of the database: the one of the module, or the one of RDS with `password.managed_by_rds`. Who reads it needs `secretsmanager:GetSecretValue` on it."
  value       = local.managed_password ? aws_db_instance.this.master_user_secret[0].secret_arn : aws_secretsmanager_secret_version.connection[0].secret_arn
}

output "password_version_id" {
  description = "Version of the secret that holds the password, which a replica reads it by. Null with `password.managed_by_rds`."
  value       = local.replica ? var.replica_of.password_version_id : one(aws_secretsmanager_secret_version.password[*].version_id)
}

output "ecs_secrets" {
  description = "References to the keys of the secret, ready for the `secrets` of the `ecs-service` module: `username`, `password` and each connection string. They carry the version of the secret, so a new password replaces the tasks in the same apply, except with `password.managed_by_rds`, where the references have none and RDS changes the password by itself."
  value = local.managed_password ? {
    for key in ["username", "password"] : key => "${aws_db_instance.this.master_user_secret[0].secret_arn}:${key}::"
    } : {
    for key in concat(["username", "password"], keys(var.connection_strings)) : key => "${aws_secretsmanager_secret.this[0].arn}:${key}::${aws_secretsmanager_secret_version.connection[0].version_id}"
  }

  # Who reads them connects: the rules that let them in come first.
  depends_on = [aws_vpc_security_group_ingress_rule.client_group, aws_vpc_security_group_egress_rule.client_group, aws_vpc_security_group_ingress_rule.client_range]
}

output "security_group_id" {
  description = "ID of the security group of the database, or null without `security_group`."
  value       = one(aws_security_group.this[*].id)
}

output "log_group_names" {
  description = "Names of the log groups of the database."
  value       = [for group in aws_cloudwatch_log_group.this : group.name]
}
