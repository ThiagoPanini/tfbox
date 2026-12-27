# Who may open the distribution. No override_during: a computed value that the module leaves out stays unknown in the
# plan, so these runs see the empty lists that turn the countries and the signed links off.
mock_provider "aws" {}

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
    api  = { http = { host = "api.example.com" } }
  }
  default_behavior = { origin = "site" }
  behaviors        = [{ path = "/api/*", origin = "api" }]
}

run "lets_everyone_in_by_default" {
  command = plan

  # Trivy does not flag a web ACL of null, so this is the only check of the default.
  assert {
    condition     = aws_cloudfront_distribution.this.web_acl_id == null
    error_message = "Without web_acl, the distribution must have none."
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.restrictions[0].geo_restriction[0].restriction_type == "none" &&
      length(aws_cloudfront_distribution.this.restrictions[0].geo_restriction[0].locations) == 0
    )
    error_message = "No country must be restricted, and the empty list must be written."
  }

  assert {
    condition = alltrue([
      for behavior in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      length(behavior.trusted_key_groups) == 0
    ])
    error_message = "No path must ask for signed links, and the empty list must be written."
  }
}

# Out of the real apply by exclusion: a distribution takes either allow or deny, and `complete` uses deny.
run "takes_only_the_countries_of_allow" {
  command = plan

  variables {
    geo_restriction = { allow = ["PT", "BR"] }
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.restrictions[0].geo_restriction[0].restriction_type == "whitelist" &&
      aws_cloudfront_distribution.this.restrictions[0].geo_restriction[0].locations == toset(["BR", "PT"])
    )
    error_message = "allow must let only its countries in."
  }
}

run "refuses_the_countries_of_deny" {
  command = plan

  variables {
    geo_restriction = { deny = ["KP"] }
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.restrictions[0].geo_restriction[0].restriction_type == "blacklist" &&
      aws_cloudfront_distribution.this.restrictions[0].geo_restriction[0].locations == toset(["KP"])
    )
    error_message = "deny must keep its countries out."
  }
}

# Out of the real apply for being a security boundary: the test role reaches no web ACL.
run "attaches_the_web_acl" {
  command = plan

  variables {
    web_acl = { arn = "arn:aws:wafv2:us-east-1:123456789012:global/webacl/example/00000000-0000-0000-0000-000000000000" }
  }

  assert {
    condition     = aws_cloudfront_distribution.this.web_acl_id == "arn:aws:wafv2:us-east-1:123456789012:global/webacl/example/00000000-0000-0000-0000-000000000000"
    error_message = "The distribution must take the web ACL of web_acl."
  }
}

# Out of the real apply for being a security boundary: the test role creates no key group.
run "serves_a_path_only_to_signed_links" {
  command = plan

  variables {
    default_behavior = { origin = "site", trusted_key_group_ids = ["11111111-1111-1111-1111-111111111111"] }
    behaviors = [
      { path = "/api/*", origin = "api" },
      { path = "/private/*", origin = "site", trusted_key_group_ids = ["33333333-3333-3333-3333-333333333333", "22222222-2222-2222-2222-222222222222"] },
    ]
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.default_cache_behavior[0].trusted_key_groups == tolist(["11111111-1111-1111-1111-111111111111"]) &&
      length(aws_cloudfront_distribution.this.ordered_cache_behavior[0].trusted_key_groups) == 0 &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[1].trusted_key_groups == tolist(["22222222-2222-2222-2222-222222222222", "33333333-3333-3333-3333-333333333333"])
    )
    error_message = "Each path must ask for a link signed by its key groups, and the others for none."
  }
}

# Whoever passes on the variables of their own module sends null for what they did not set.
run "takes_a_null_for_no_restriction" {
  command = plan

  variables {
    geo_restriction  = { allow = ["BR"], deny = null }
    default_behavior = { origin = "site", trusted_key_group_ids = null }
    behaviors        = [{ path = "/api/*", origin = "api", trusted_key_group_ids = null }]
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.restrictions[0].geo_restriction[0].locations == toset(["BR"]) &&
      length(aws_cloudfront_distribution.this.default_cache_behavior[0].trusted_key_groups) == 0 &&
      length(aws_cloudfront_distribution.this.ordered_cache_behavior[0].trusted_key_groups) == 0
    )
    error_message = "A null list must be an empty one."
  }
}

run "a_regional_web_ACL" {
  command = plan

  variables {
    web_acl = { arn = "arn:aws:wafv2:ca-central-1:123456789012:regional/webacl/example/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.web_acl]
}

run "countries_both_allowed_and_refused" {
  command = plan

  variables {
    geo_restriction = { allow = ["BR"], deny = ["US"] }
  }

  expect_failures = [var.geo_restriction]
}

run "a_country_code_in_lower_case" {
  command = plan

  variables {
    geo_restriction = { allow = ["br"] }
  }

  expect_failures = [var.geo_restriction]
}
