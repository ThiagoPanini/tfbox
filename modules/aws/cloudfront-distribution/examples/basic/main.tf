module "site" {
  source = "../../"

  name = "${var.name_prefix}basic"

  origins = {
    site = {
      s3 = {
        arn                         = aws_s3_bucket.site.arn
        bucket_regional_domain_name = aws_s3_bucket.site.bucket_regional_domain_name
      }
    }
  }

  # /about answers with /about/index.html, as a static site publishes it.
  default_behavior = { origin = "site", pages = "directory" }

  # The apply does not wait for every edge location. Leave it out to know when the change is everywhere.
  wait_for_deployment = false

  tags = {
    Name    = "${var.name_prefix}basic"
    example = "basic"
  }
}

# trivy:ignore:AWS-0132 -- The pages are public, and the key that S3 manages already encrypts them.
resource "aws_s3_bucket" "site" {
  bucket = "${var.name_prefix}basic"

  tags = { Name = "${var.name_prefix}basic" }
}

resource "aws_s3_bucket_public_access_block" "site" {
  bucket = aws_s3_bucket.site.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# AWS keeps a single policy per bucket, and whoever owns the bucket writes it.
resource "aws_s3_bucket_policy" "site" {
  bucket = aws_s3_bucket.site.id
  policy = module.site.s3_bucket_policies["site"]
}
