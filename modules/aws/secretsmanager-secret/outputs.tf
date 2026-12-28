output "name" {
  description = "Name of the secret."
  value       = aws_secretsmanager_secret.this.name
}

output "arn" {
  description = "ARN of the secret, for the policy of whoever reads it. It does not wait for the keys, so `access_policy` and the policy of the rotation function can name it. What needs a key in place takes `ecs_secrets` or `version_ids`."
  value       = aws_secretsmanager_secret.this.arn
}

output "ecs_secrets" {
  description = "Reference to each key, by name, for the `secrets` of the `ecs-service` module. The one of a key that Terraform writes has its version, so it changes with the value and replaces the tasks. The one of a key written outside is always of the current value."
  value = {
    for key in keys(var.keys) : key =>
    "${aws_secretsmanager_secret.this.arn}:${key}::${try(aws_secretsmanager_secret_version.key[key].version_id, "")}"
  }
}

output "version_ids" {
  description = "Version of the secret where each key that Terraform writes is, by name, for whoever reads the secret without ECS. The keys written outside are in the current version."
  value       = { for key, version in aws_secretsmanager_secret_version.key : key => version.version_id }
}

output "replica_arns" {
  description = "ARN of each replica, by region."
  value = {
    for region in keys(var.replicas) : region =>
    replace(aws_secretsmanager_secret.this.arn, ":secretsmanager:${aws_secretsmanager_secret.this.region}:", ":secretsmanager:${region}:")
  }
}
