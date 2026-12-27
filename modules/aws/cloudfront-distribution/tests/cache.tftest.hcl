mock_provider "aws" {}

# The managed policies of AWS, by their IDs:
#   CachingOptimized                            658327ea-f89d-4fab-a63d-7e88639e58f6
#   CachingDisabled                             4135ea2d-6df8-44a3-9df3-4b5a84be39ad
#   UseOriginCacheControlHeaders-QueryStrings   4cc15a8a-d715-48a4-82b8-cc0b614638fe
#   AllViewer                                   216adef6-5c7f-47e4-b989-5492eafa07d3
#   AllViewerExceptHostHeader                   b689b0a8-53d0-40ab-baf2-68738e2966ac
#   HostHeaderOnly                              bf0718e1-ba1e-49d1-88b1-f726733018ae
#   SecurityHeadersPolicy                       67f7725c-6f97-4210-82d7-5512b31e9d03

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
    api  = { http = { host = "api.example.com" } }
    web  = { http = { host = "web.example.com" }, forward_host = true }
  }
  default_behavior = { origin = "site" }
}

run "caches_the_files_of_a_bucket_and_sends_it_nothing_of_the_visitor" {
  command = plan

  assert {
    condition = (
      aws_cloudfront_distribution.this.default_cache_behavior[0].cache_policy_id == "658327ea-f89d-4fab-a63d-7e88639e58f6" &&
      aws_cloudfront_distribution.this.default_cache_behavior[0].origin_request_policy_id == null
    )
    error_message = "A bucket must be cached with CachingOptimized, and receive nothing of the visitor."
  }
}

run "caches_no_server_by_default" {
  command = plan

  variables {
    behaviors = [{ path = "/api/*", origin = "api" }, { path = "/web/*", origin = "web" }]
  }

  # Without forward_host the server receives everything but the Host, and with it, everything.
  assert {
    condition = [
      for behavior in aws_cloudfront_distribution.this.ordered_cache_behavior : "${behavior.cache_policy_id} ${behavior.origin_request_policy_id}"
      ] == [
      "4135ea2d-6df8-44a3-9df3-4b5a84be39ad b689b0a8-53d0-40ab-baf2-68738e2966ac",
      "4135ea2d-6df8-44a3-9df3-4b5a84be39ad 216adef6-5c7f-47e4-b989-5492eafa07d3",
    ]
    error_message = "A server must not be cached, and must receive what the visitor sent, with the Host only when forward_host is on."
  }
}

run "obeys_the_cache_control_of_an_origin_that_receives_the_host" {
  command = plan

  variables {
    behaviors = [{ path = "/web/*", origin = "web", cache = "origin" }]
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].cache_policy_id == "4cc15a8a-d715-48a4-82b8-cc0b614638fe" &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].origin_request_policy_id == "216adef6-5c7f-47e4-b989-5492eafa07d3"
    )
    error_message = "cache = \"origin\" must obey the Cache-Control of the origin, which receives everything."
  }
}

# Only the Host goes along with a cache that ignores the cookies, which keeps the answer to one visitor away from the others.
run "sends_no_cookie_to_a_server_that_it_caches" {
  command = plan

  variables {
    behaviors = [{ path = "/api/*", origin = "api", cache = "optimized" }, { path = "/web/*", origin = "web", cache = "optimized" }]
  }

  assert {
    condition     = [for behavior in aws_cloudfront_distribution.this.ordered_cache_behavior : behavior.cache_policy_id] == ["658327ea-f89d-4fab-a63d-7e88639e58f6", "658327ea-f89d-4fab-a63d-7e88639e58f6"]
    error_message = "cache = \"optimized\" must use CachingOptimized."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.ordered_cache_behavior[0].origin_request_policy_id == null
    error_message = "A server that is cached and does not take the Host must receive nothing of the visitor."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.ordered_cache_behavior[1].origin_request_policy_id == "bf0718e1-ba1e-49d1-88b1-f726733018ae"
    error_message = "A server that is cached and takes the Host must receive nothing else of the visitor."
  }
}

run "uses_a_cache_policy_of_the_caller_and_sends_no_cookie_along" {
  command = plan

  variables {
    behaviors = [
      { path = "/api/*", origin = "api", cache_policy_id = "00000000-0000-0000-0000-000000000001" },
      { path = "/web/*", origin = "web", cache_policy_id = "00000000-0000-0000-0000-000000000001" },
    ]
  }

  assert {
    condition     = [for behavior in aws_cloudfront_distribution.this.ordered_cache_behavior : behavior.cache_policy_id] == ["00000000-0000-0000-0000-000000000001", "00000000-0000-0000-0000-000000000001"]
    error_message = "cache_policy_id must be used as it is."
  }

  # The module cannot read the policy of the caller, so it takes it for one that ignores the cookies.
  assert {
    condition = (
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].origin_request_policy_id == null &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[1].origin_request_policy_id == "bf0718e1-ba1e-49d1-88b1-f726733018ae"
    )
    error_message = "With a policy of the caller, only the Host must go to the origin."
  }
}

run "caches_nothing_of_a_bucket_when_asked" {
  command = plan

  variables {
    default_behavior = { origin = "site", cache = "disabled" }
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.default_cache_behavior[0].cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" &&
      aws_cloudfront_distribution.this.default_cache_behavior[0].origin_request_policy_id == null
    )
    error_message = "cache = \"disabled\" must use CachingDisabled, and send nothing of the visitor to a bucket."
  }
}

run "takes_the_policies_of_the_caller_by_their_ids" {
  command = plan

  variables {
    default_behavior = { origin = "api", origin_request_policy_id = "00000000-0000-0000-0000-000000000002", response_headers_policy_id = "00000000-0000-0000-0000-000000000003" }
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.default_cache_behavior[0].origin_request_policy_id == "00000000-0000-0000-0000-000000000002" &&
      aws_cloudfront_distribution.this.default_cache_behavior[0].response_headers_policy_id == "00000000-0000-0000-0000-000000000003"
    )
    error_message = "origin_request_policy_id and response_headers_policy_id must be used as they are."
  }
}

run "adds_the_security_headers_of_aws_to_every_answer_by_default" {
  command = plan

  variables {
    behaviors = [{ path = "/api/*", origin = "api" }]
  }

  assert {
    condition = alltrue([
      for behavior in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      behavior.response_headers_policy_id == "67f7725c-6f97-4210-82d7-5512b31e9d03"
    ])
    error_message = "Every path must answer with the SecurityHeadersPolicy of AWS."
  }
}

run "reads_no_cache_tag_by_default" {
  command = plan

  assert {
    condition     = length(aws_cloudfront_distribution.this.cache_tag_config) == 0
    error_message = "Without cache_tag_header, the distribution must read no tag of the answers."
  }
}

run "reads_the_tags_of_each_object_from_the_header_of_cache_tag_header" {
  command = plan

  variables {
    cache_tag_header = "Cache-Tag"
  }

  # AWS keeps the name in lower case: any other one would change the distribution in every plan.
  assert {
    condition     = aws_cloudfront_distribution.this.cache_tag_config[0].header_name == "cache-tag"
    error_message = "The distribution must read the tags of each object from the header of cache_tag_header, in lower case."
  }
}

run "default_behavior_an_unknown_cache" {
  command = plan

  variables {
    default_behavior = { origin = "site", cache = "fast" }
  }

  expect_failures = [var.default_behavior]
}

run "default_behavior_two_cache_policies" {
  command = plan

  variables {
    default_behavior = { origin = "site", cache = "disabled", cache_policy_id = "658327ea-f89d-4fab-a63d-7e88639e58f6" }
  }

  expect_failures = [var.default_behavior]
}

run "default_behavior_the_cache_of_an_origin_without_the_host" {
  command = plan

  variables {
    default_behavior = { origin = "api", cache = "origin" }
  }

  expect_failures = [var.default_behavior]
}

run "default_behavior_the_name_of_a_policy" {
  command = plan

  variables {
    default_behavior = { origin = "site", cache_policy_id = "Managed-CachingOptimized" }
  }

  expect_failures = [var.default_behavior]
}

# S3 would take the Host of the visitor for the name of a bucket.
run "default_behavior_the_host_for_a_bucket" {
  command = plan

  variables {
    default_behavior = { origin = "site", origin_request_policy_id = "216adef6-5c7f-47e4-b989-5492eafa07d3" }
  }

  expect_failures = [var.default_behavior]
}

run "default_behavior_the_cookies_in_a_cache_without_them" {
  command = plan

  variables {
    default_behavior = { origin = "api", cache = "optimized", origin_request_policy_id = "216adef6-5c7f-47e4-b989-5492eafa07d3" }
  }

  expect_failures = [var.default_behavior]
}

run "behaviors_an_unknown_cache" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", cache = "fast" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_two_cache_policies" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", cache = "disabled", cache_policy_id = "658327ea-f89d-4fab-a63d-7e88639e58f6" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_the_cache_of_an_origin_without_the_host" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "api", cache = "origin" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_the_name_of_a_policy" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", cache_policy_id = "Managed-CachingOptimized" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_the_host_for_a_bucket" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", origin_request_policy_id = "216adef6-5c7f-47e4-b989-5492eafa07d3" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_the_cookies_in_a_cache_without_them" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "api", cache = "optimized", origin_request_policy_id = "216adef6-5c7f-47e4-b989-5492eafa07d3" }]
  }

  expect_failures = [var.behaviors]
}

run "a_cache_tag_header_with_a_space" {
  command = plan

  variables {
    cache_tag_header = "Cache Tag"
  }

  expect_failures = [var.cache_tag_header]
}

# CloudFront keeps each answer by the address after the rewrite, without the path that took it or its origin.
run "caches_no_path_that_strips_its_prefix" {
  command = plan

  variables {
    behaviors = [
      { path = "/docs/*", origin = "site", pages = "directory", strip_prefix = true },
      { path = "/api/*", origin = "api", strip_prefix = true },
    ]
  }

  # A server still receives everything, and a bucket nothing.
  assert {
    condition = [
      for behavior in aws_cloudfront_distribution.this.ordered_cache_behavior : "${behavior.cache_policy_id} ${behavior.origin_request_policy_id == null}"
      ] == [
      "4135ea2d-6df8-44a3-9df3-4b5a84be39ad true",
      "4135ea2d-6df8-44a3-9df3-4b5a84be39ad false",
    ]
    error_message = "A path that strips its prefix must not be cached, not even on a bucket."
  }
}

run "takes_the_disabled_cache_written_on_a_path_that_strips_its_prefix" {
  command = plan

  variables {
    behaviors = [
      { path = "/docs/*", origin = "site", pages = "directory", strip_prefix = true, cache = "disabled" },
      { path = "/api/*", origin = "api", strip_prefix = true, cache_policy_id = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" },
    ]
  }

  assert {
    condition = alltrue([
      for behavior in aws_cloudfront_distribution.this.ordered_cache_behavior : behavior.cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
    ])
    error_message = "cache = \"disabled\" and the CachingDisabled policy must go with strip_prefix."
  }
}

run "behaviors_the_cache_of_a_path_that_strips_its_prefix" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", pages = "directory", strip_prefix = true, cache = "optimized" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_the_cache_of_the_origin_on_a_path_that_strips_its_prefix" {
  command = plan

  variables {
    behaviors = [{ path = "/web/*", origin = "web", strip_prefix = true, cache = "origin" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_a_cache_policy_on_a_path_that_strips_its_prefix" {
  command = plan

  variables {
    behaviors = [{ path = "/api/*", origin = "api", strip_prefix = true, cache_policy_id = "658327ea-f89d-4fab-a63d-7e88639e58f6" }]
  }

  expect_failures = [var.behaviors]
}

# Another path that asks for the same address would get the stored answer, without the code or the signed link.
run "caches_no_path_that_checks_who_asks_by_default" {
  command = plan

  variables {
    default_behavior = { origin = "site", viewer_request = { code = "function handler(event) { return event.request; }" } }
    behaviors = [
      { path = "/private/*", origin = "site", trusted_key_group_ids = ["11111111-1111-1111-1111-111111111111"] },
      { path = "/assets/*", origin = "site", viewer_response = { code = "function handler(event) { return event.response; }" } },
    ]
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.default_cache_behavior[0].cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
    )
    error_message = "A path with viewer_request or trusted_key_group_ids must not be cached by default."
  }

  # The code of the answers checks nothing on the request: the files of its path are cached.
  assert {
    condition     = aws_cloudfront_distribution.this.ordered_cache_behavior[1].cache_policy_id == "658327ea-f89d-4fab-a63d-7e88639e58f6"
    error_message = "A path of a bucket without viewer_request or trusted_key_group_ids must be cached."
  }
}

run "caches_a_path_that_checks_who_asks_when_asked" {
  command = plan

  variables {
    default_behavior = { origin = "site", cache = "optimized", viewer_request = { code = "function handler(event) { return event.request; }" } }
    behaviors = [
      { path = "/private/*", origin = "site", cache = "optimized", trusted_key_group_ids = ["11111111-1111-1111-1111-111111111111"] },
      { path = "/club/*", origin = "site", cache_policy_id = "00000000-0000-0000-0000-000000000001", viewer_request = { code = "function handler(event) { return event.request; }" } },
    ]
  }

  assert {
    condition = concat(
      [aws_cloudfront_distribution.this.default_cache_behavior[0].cache_policy_id],
      [for behavior in aws_cloudfront_distribution.this.ordered_cache_behavior : behavior.cache_policy_id],
    ) == ["658327ea-f89d-4fab-a63d-7e88639e58f6", "658327ea-f89d-4fab-a63d-7e88639e58f6", "00000000-0000-0000-0000-000000000001"]
    error_message = "cache and cache_policy_id must turn the cache of such a path on."
  }
}
