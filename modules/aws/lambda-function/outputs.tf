output "name" {
  description = "Function name."
  value       = aws_lambda_function.this.function_name
}

output "arn" {
  description = "Function ARN."
  value       = aws_lambda_function.this.arn
}

output "role_arn" {
  description = "ARN of the role the function runs with."
  value       = aws_lambda_function.this.role
}

output "timeout" {
  description = "Time the function may run, in seconds."
  value       = aws_lambda_function.this.timeout
}

output "security_group_id" {
  description = "ID of the security group created for the function, or null when there is none."
  value       = one(aws_security_group.this[*].id)
}
