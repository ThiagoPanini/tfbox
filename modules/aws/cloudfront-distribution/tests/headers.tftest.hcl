mock_provider "aws" {
  override_during = plan

  mock_resource "aws_cloudfront_response_headers_policy" {
    defaults = {
      id = "11111111-2222-3333-4444-555555555555"
    }
  }
}

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
    api  = { http = { host = "api.example.com" } }
  }
  default_behavior = { origin = "site" }
  behaviors = [
    { path = "/api/*", origin = "api" },
    { path = "/downloads/*", origin = "site", response_headers_policy_id = "eaab4381-ed33-4a86-88ca-d9558dc6cd63" },
  ]
}

run "answers_with_the_managed_security_headers_by_default" {
  command = plan

  assert {
    condition = (
      length(aws_cloudfront_response_headers_policy.this) == 0 &&
      aws_cloudfront_distribution.this.default_cache_behavior[0].response_headers_policy_id == "67f7725c-6f97-4210-82d7-5512b31e9d03" &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].response_headers_policy_id == "67f7725c-6f97-4210-82d7-5512b31e9d03" &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[1].response_headers_policy_id == "eaab4381-ed33-4a86-88ca-d9558dc6cd63"
    )
    error_message = "Without response_headers, the module must create no policy, and use the managed SecurityHeadersPolicy."
  }
}

run "gives_its_own_policy_to_every_path_without_one" {
  command = plan

  variables {
    response_headers = {}
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.default_cache_behavior[0].response_headers_policy_id == "11111111-2222-3333-4444-555555555555" &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].response_headers_policy_id == "11111111-2222-3333-4444-555555555555"
    )
    error_message = "The policy of response_headers must apply to every path without response_headers_policy_id."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.ordered_cache_behavior[1].response_headers_policy_id == "eaab4381-ed33-4a86-88ca-d9558dc6cd63"
    error_message = "A path with a policy of its own must keep it."
  }
}

# What the managed policy sends, but the X-XSS-Protection, which browsers no longer use.
run "repeats_the_managed_policy_by_default" {
  command = plan

  variables {
    response_headers = {}
  }

  # Only X-Content-Type-Options takes the place of the header of the origin.
  assert {
    condition = (
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].content_type_options[0].override &&
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].frame_options[0].frame_option == "SAMEORIGIN" &&
      !aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].frame_options[0].override &&
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].referrer_policy[0].referrer_policy == "strict-origin-when-cross-origin" &&
      !aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].referrer_policy[0].override
    )
    error_message = "The policy must send the frame and referrer headers of the managed one, only when the origin did not."
  }

  assert {
    condition = (
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].strict_transport_security[0].access_control_max_age_sec == 31536000 &&
      !aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].strict_transport_security[0].include_subdomains &&
      !aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].strict_transport_security[0].preload &&
      !aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].strict_transport_security[0].override
    )
    error_message = "HSTS must last a year, without subdomains or preload, only when the origin did not send it."
  }

  assert {
    condition = (
      length(aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].content_security_policy) == 0 &&
      length(aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].xss_protection) == 0 &&
      length(aws_cloudfront_response_headers_policy.this[0].custom_headers_config) == 0 &&
      length(aws_cloudfront_response_headers_policy.this[0].remove_headers_config) == 0
    )
    error_message = "By default, the policy must have no content security policy, no X-XSS-Protection and no other header."
  }
}

run "takes_every_header" {
  command = plan

  variables {
    response_headers = {
      content_security_policy = "default-src 'self'; frame-ancestors 'none'"
      frame_options           = "DENY"
      referrer_policy         = "same-origin"
      hsts                    = { max_age_in_seconds = 63072000, include_subdomains = true, preload = true }
      custom                  = { Permissions-Policy = "camera=(), microphone=()" }
      remove                  = ["Server", "X-Powered-By"]
    }
  }

  assert {
    condition = (
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].content_security_policy[0].content_security_policy == "default-src 'self'; frame-ancestors 'none'" &&
      !aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].content_security_policy[0].override &&
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].frame_options[0].frame_option == "DENY" &&
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].referrer_policy[0].referrer_policy == "same-origin" &&
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].strict_transport_security[0].access_control_max_age_sec == 63072000 &&
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].strict_transport_security[0].include_subdomains &&
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].strict_transport_security[0].preload
    )
    error_message = "The security headers must take the values of response_headers."
  }

  assert {
    condition = (
      one(aws_cloudfront_response_headers_policy.this[0].custom_headers_config[0].items).header == "Permissions-Policy" &&
      one(aws_cloudfront_response_headers_policy.this[0].custom_headers_config[0].items).value == "camera=(), microphone=()" &&
      one(aws_cloudfront_response_headers_policy.this[0].custom_headers_config[0].items).override &&
      toset([for item in aws_cloudfront_response_headers_policy.this[0].remove_headers_config[0].items : item.header]) == toset(["Server", "X-Powered-By"])
    )
    error_message = "custom must add its headers in the place of the ones of the origin, and remove take headers out."
  }
}

# Whoever passes on the variables of their own module sends null for what they did not set.
run "takes_a_null_for_the_default_of_a_header" {
  command = plan

  variables {
    response_headers = { frame_options = null, referrer_policy = null, hsts = { max_age_in_seconds = null }, custom = null, remove = null }
  }

  assert {
    condition = (
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].frame_options[0].frame_option == "SAMEORIGIN" &&
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].referrer_policy[0].referrer_policy == "strict-origin-when-cross-origin" &&
      aws_cloudfront_response_headers_policy.this[0].security_headers_config[0].strict_transport_security[0].access_control_max_age_sec == 31536000 &&
      length(aws_cloudfront_response_headers_policy.this[0].custom_headers_config) == 0 &&
      length(aws_cloudfront_response_headers_policy.this[0].remove_headers_config) == 0
    )
    error_message = "A null attribute of response_headers must fall back to its default."
  }
}

run "a_frame_option_that_browsers_no_longer_take" {
  command = plan

  variables {
    response_headers = { frame_options = "ALLOW-FROM https://example.com" }
  }

  expect_failures = [var.response_headers]
}

run "an_unknown_referrer_policy" {
  command = plan

  variables {
    response_headers = { referrer_policy = "none" }
  }

  expect_failures = [var.response_headers]
}

run "a_negative_age_of_HSTS" {
  command = plan

  variables {
    response_headers = { hsts = { max_age_in_seconds = -1 } }
  }

  expect_failures = [var.response_headers]
}

run "a_preload_without_the_subdomains" {
  command = plan

  variables {
    response_headers = { hsts = { preload = true } }
  }

  expect_failures = [var.response_headers]
}

run "a_preload_with_an_age_under_a_year" {
  command = plan

  variables {
    response_headers = { hsts = { preload = true, include_subdomains = true, max_age_in_seconds = 31535999 } }
  }

  expect_failures = [var.response_headers]
}

run "a_security_header_in_custom" {
  command = plan

  variables {
    response_headers = { custom = { X-Frame-Options = "DENY" } }
  }

  expect_failures = [var.response_headers]
}

run "an_hsts_age_above_two_years" {
  command = plan

  variables {
    response_headers = { hsts = { max_age_in_seconds = 63072001 } }
  }

  expect_failures = [var.response_headers]
}
