mock_provider "aws" {}

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
    api  = { http = { host = "api.example.com" } }
  }
  default_behavior = { origin = "site" }
  behaviors = [
    { path = "/api/*", origin = "api" },
    { path = "/api", origin = "api" },
    { path = "*.png", origin = "site" },
  ]
}

run "tries_the_paths_in_the_order_of_the_list" {
  command = plan

  assert {
    condition = [
      for behavior in aws_cloudfront_distribution.this.ordered_cache_behavior : "${behavior.path_pattern} ${behavior.target_origin_id}"
    ] == ["/api/* api", "/api api", "*.png site"]
    error_message = "Each path must go to its origin, in the order of behaviors."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.default_cache_behavior[0].target_origin_id == "site"
    error_message = "What no path takes must go to the origin of default_behavior."
  }
}

run "takes_only_reads_from_a_bucket_and_every_method_from_a_server" {
  command = plan

  assert {
    condition = (
      aws_cloudfront_distribution.this.default_cache_behavior[0].allowed_methods == toset(["GET", "HEAD"]) &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].allowed_methods == toset(["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]) &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[2].allowed_methods == toset(["GET", "HEAD"])
    )
    error_message = "A bucket must only take GET and HEAD, and a server all seven methods."
  }

  assert {
    condition = alltrue([
      for behavior in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      behavior.cached_methods == toset(["GET", "HEAD"])
    ])
    error_message = "Only the answers to GET and HEAD must be cached."
  }
}

run "redirects_to_https_and_compresses_every_path_by_default" {
  command = plan

  assert {
    condition = alltrue([
      for behavior in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      behavior.viewer_protocol_policy == "redirect-to-https" && behavior.compress
    ])
    error_message = "Each path must send HTTP to HTTPS and compress its answers."
  }
}

run "takes_the_settings_of_a_path" {
  command = plan

  variables {
    default_behavior = { origin = "api", https_only = true, compress = false, allowed_methods = ["GET", "HEAD", "OPTIONS"] }
    behaviors = [
      { path = "/api/*", origin = "api", https_only = true, compress = false, allowed_methods = ["GET", "HEAD"] },
    ]
  }

  assert {
    condition = alltrue([
      for behavior in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      behavior.viewer_protocol_policy == "https-only" && !behavior.compress
    ])
    error_message = "https_only must refuse HTTP, and compress = false must turn the compression off."
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.default_cache_behavior[0].allowed_methods == toset(["GET", "HEAD", "OPTIONS"]) &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].allowed_methods == toset(["GET", "HEAD"])
    )
    error_message = "allowed_methods must limit the methods of the path."
  }
}

# What AWS or the provider would keep from before, if the module left it out.
run "writes_on_every_path_what_the_provider_would_not_empty" {
  command = plan

  assert {
    condition = alltrue([
      for behavior in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      length(behavior.grpc_config) == 1 && !behavior.grpc_config[0].enabled && behavior.trusted_key_groups != null && length(behavior.trusted_key_groups) == 0
    ])
    error_message = "Each path must turn gRPC and the signed links off, explicitly."
  }

  assert {
    condition = alltrue([
      for behavior in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      behavior.min_ttl == null
    ])
    error_message = "A path with a cache policy must have no TTL of its own."
  }
}

run "default_behavior_an_unknown_origin" {
  command = plan

  variables {
    default_behavior = { origin = "other" }
  }

  expect_failures = [var.default_behavior]
}

run "default_behavior_a_single_method" {
  command = plan

  variables {
    default_behavior = { origin = "site", allowed_methods = ["GET"] }
  }

  expect_failures = [var.default_behavior]
}

run "a_path_without_the_first_slash" {
  command = plan

  variables {
    behaviors = [{ path = "api/*", origin = "api" }]
  }

  expect_failures = [var.behaviors]
}

run "the_path_of_the_default_behavior" {
  command = plan

  variables {
    behaviors = [{ path = "/*", origin = "api" }]
  }

  expect_failures = [var.behaviors]
}

run "a_repeated_path" {
  command = plan

  variables {
    behaviors = [{ path = "/api/*", origin = "api" }, { path = "/api/*", origin = "api" }]
  }

  expect_failures = [var.behaviors]
}

run "a_path_covered_by_an_earlier_one" {
  command = plan

  variables {
    behaviors = [{ path = "/api/*", origin = "api" }, { path = "/api/v1/*", origin = "api" }]
  }

  expect_failures = [var.behaviors]
}

# The bucket would list its objects to anyone.
run "the_root_of_a_bucket" {
  command = plan

  variables {
    behaviors = [{ path = "/", origin = "site" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_an_unknown_origin" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "other" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_a_single_method" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", allowed_methods = ["GET"] }]
  }

  expect_failures = [var.behaviors]
}
