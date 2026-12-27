output "name" {
  description = "Bucket name. It does not wait for the policy: what writes in the bucket takes it from `ready`."
  # Neither this output nor the next two wait for the rest of the bucket. The policy of a distribution or
  # of a queue names the bucket, and the bucket waits for that policy: with a depends_on here, Terraform
  # finds a cycle.
  value = aws_s3_bucket.this.bucket
}

output "arn" {
  description = "Bucket ARN, which a document of `access_policies` or the policy of a function, a queue or a role can name."
  value       = aws_s3_bucket.this.arn
}

output "bucket_regional_domain_name" {
  description = "Domain name of the bucket in its region, which the origin of a CloudFront distribution takes."
  value       = aws_s3_bucket.this.bucket_regional_domain_name
}

output "ready" {
  description = "The `name` and the `arn` of the bucket, only known when it can be written in: with its public access blocked, its policy, its encryption, its versioning and its lock in place. For what writes in the bucket, or tests that it can, in the same apply, such as the log of a load balancer or the replication of another bucket. It must not be used in `access_policies`, which it waits for."
  value = {
    name = aws_s3_bucket.this.bucket
    arn  = aws_s3_bucket.this.arn
  }

  # Not the lifecycle rules, which take a minute and do not get in the way of who writes.
  depends_on = [
    aws_s3_bucket_public_access_block.this,
    aws_s3_bucket_policy.this,
    aws_s3_bucket_server_side_encryption_configuration.this,
    aws_s3_bucket_versioning.this,
    aws_s3_bucket_object_lock_configuration.this,
  ]
}
