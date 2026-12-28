module "site" {
  source = "../../"

  name        = "${var.name_prefix}complete"
  description = "Site, downloads and API under one address"

  origins = {
    site = {
      s3 = {
        arn                         = aws_s3_bucket.site.arn
        bucket_regional_domain_name = aws_s3_bucket.site.bucket_regional_domain_name
      }
      path                          = "/releases/42"
      connection_attempts           = 2
      connection_timeout_in_seconds = 5
    }
    api = {
      http                         = { host = "www.example.com" }
      path                         = "/v1"
      headers                      = { X-Example-Origin = "complete" }
      timeout_in_seconds           = 20
      keepalive_timeout_in_seconds = 60
      total_timeout_in_seconds     = 60
      shield_region                = "us-east-1"
    }
    web = {
      http         = { host = "www.example.com" }
      protocol     = "http"
      port         = 8080
      forward_host = true
    }
  }

  # The pages of a static site, with the final slash, behind a password.
  default_behavior = {
    origin         = "site"
    pages          = "directory"
    trailing_slash = "add"
    viewer_request = {
      code            = file("${path.module}/preview-password.js")
      key_value_store = { arn = aws_cloudfront_key_value_store.main.arn }
    }
  }

  behaviors = [
    # The API gets /api/orders as /orders.
    { path = "/api/*", origin = "api", https_only = true, strip_prefix = true },
    { path = "/news/*", origin = "web", cache = "origin", compress = false },
    { path = "/assets/*", origin = "web", cache = "optimized", allowed_methods = ["GET", "HEAD", "OPTIONS"] },
    # A ready policy goes by its ID and takes the place of response_headers, and code of your own runs on
    # each answer. This one is CORS-with-preflight-and-SecurityHeadersPolicy, of AWS.
    {
      path                       = "/downloads/*"
      origin                     = "site"
      response_headers_policy_id = "eaab4381-ed33-4a86-88ca-d9558dc6cd63"
      viewer_response            = { code = file("${path.module}/download-header.js") }
    },
    # So do the other policies: these are CachingOptimizedForUncompressedObjects and UserAgentRefererHeaders, of AWS.
    { path = "/raw/*", origin = "api", cache_policy_id = "b2884449-e4de-46a7-ac36-70bc7f1ddd6d", origin_request_policy_id = "acba4595-bd28-49b8-b9fe-13317c0390fa" },
  ]

  # An address of the site, written as trailing_slash would, and one outside it.
  redirects = {
    paths = {
      "/old"  = "/new/"
      "/docs" = "https://www.example.com/docs"
    }
  }

  # CloudFront reads the error pages through the distribution, here from the bucket. The example does not upload them.
  errors = {
    404 = { page = "/404.html" }
    503 = { page = "/maintenance.html", status = 503, cache_ttl_in_seconds = 0 }
  }

  response_headers = {
    content_security_policy = "default-src 'self'; frame-ancestors 'none'"
    frame_options           = "DENY"
    referrer_policy         = "same-origin"
    hsts                    = { max_age_in_seconds = 63072000, include_subdomains = true, preload = true }
    custom                  = { Permissions-Policy = "camera=(), microphone=()" }
    remove                  = ["Server"]
  }

  access_logs = {
    retention_in_days = 1
    fields            = ["timestamp(ms)", "cs-method", "cs-uri-stem", "sc-status", "time-taken"]
  }

  web_acl             = { arn = aws_wafv2_web_acl.main.arn }
  geo_restriction     = { deny = ["KP"] }
  price_class         = "PriceClass_100"
  http_version        = "http2"
  ipv6                = false
  cache_tag_header    = "Cache-Tag"
  wait_for_deployment = false

  tags = {
    Name    = "${var.name_prefix}complete"
    example = "complete"
  }
}

# The store of the passwords of the previews is yours: the code of viewer_request reads it.
resource "aws_cloudfront_key_value_store" "main" {
  name    = "${var.name_prefix}complete"
  comment = "Passwords of the previews"

  tags = { Name = "${var.name_prefix}complete" }
}

# trivy:ignore:AWS-0132 -- The pages are public, and the key that S3 manages already encrypts them.
resource "aws_s3_bucket" "site" {
  bucket = "${var.name_prefix}complete"

  tags = { Name = "${var.name_prefix}complete" }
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

# Without rules, it lets everything through. AWS only has a web ACL of CloudFront in us-east-1.
resource "aws_wafv2_web_acl" "main" {
  region = "us-east-1"
  name   = "${var.name_prefix}complete"
  scope  = "CLOUDFRONT"

  default_action {
    allow {}
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.name_prefix}complete"
    sampled_requests_enabled   = true
  }

  tags = { Name = "${var.name_prefix}complete" }
}
