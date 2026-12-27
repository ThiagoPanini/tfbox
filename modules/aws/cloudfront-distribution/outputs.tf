output "id" {
  description = "Distribution ID, which a pipeline needs to clear the cache."
  value       = aws_cloudfront_distribution.this.id
}

output "arn" {
  description = "Distribution ARN."
  value       = aws_cloudfront_distribution.this.arn
}

output "dns_name" {
  description = "Domain name that CloudFront gave to the distribution, such as d111111abcdef8.cloudfront.net, for the alias record of a domain."
  value       = aws_cloudfront_distribution.this.domain_name
}

output "zone_id" {
  description = "ID of the Route 53 zone of the domain name, which an alias record requires."
  value       = aws_cloudfront_distribution.this.hosted_zone_id
}

output "s3_bucket_policies" {
  description = "Policy that lets this distribution, and no other, read each bucket, in JSON, by the name of the origin: it lets the distribution read the objects under `path` and list the bucket, so that a missing file answers 404 and not 403. AWS keeps a single policy per bucket, so whoever owns it writes the policy, joined with the one that the bucket already has. Without it, every request to the bucket answers 403, and the plan does not warn. A bucket encrypted with a KMS key of your own also needs the policy of the key to let CloudFront use it."
  value = {
    for key, origin in local.origins : key => jsonencode({
      Version = "2012-10-17"
      Statement = [
        {
          Sid       = "CloudFrontReads${aws_cloudfront_distribution.this.id}${substr(md5(key), 0, 6)}"
          Effect    = "Allow"
          Principal = { Service = "cloudfront.amazonaws.com" }
          Action    = "s3:GetObject"
          Resource  = "${origin.s3.arn}${origin.path == null ? "" : origin.path}/*"
          Condition = { StringEquals = { "AWS:SourceArn" = aws_cloudfront_distribution.this.arn } }
        },
        {
          Sid       = "CloudFrontLists${aws_cloudfront_distribution.this.id}${substr(md5(key), 0, 6)}"
          Effect    = "Allow"
          Principal = { Service = "cloudfront.amazonaws.com" }
          Action    = "s3:ListBucket"
          Resource  = origin.s3.arn
          Condition = { StringEquals = { "AWS:SourceArn" = aws_cloudfront_distribution.this.arn } }
        },
      ]
    }) if origin.type == "s3"
  }
}

output "access_log_group_name" {
  description = "Name of the log group of the access log, in us-east-1, or null without it."
  value       = one(aws_cloudwatch_log_group.access[*].name)
}
