output "arn" {
  description = "ARN of the layer version, which is what a Lambda function takes."
  value       = aws_lambda_layer_version.this.arn
}
