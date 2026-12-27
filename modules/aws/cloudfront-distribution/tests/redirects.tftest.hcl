# The domains and the paths that only send the visitor to another. The runs of redirects.hosts set the certificate
# that each of those domains needs.
mock_provider "aws" {}

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
    api  = { http = { host = "api.example.com" } }
  }
  default_behavior = { origin = "site" }
}

run "a_redirect_of_every_name_of_a_domain" {
  command = plan

  variables {
    redirects   = { hosts = { "*.example.com" = "example.com" } }
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.redirects]
}

run "a_redirect_from_a_domain_with_a_capital_letter" {
  command = plan

  variables {
    redirects   = { hosts = { "WWW.example.com" = "example.com" } }
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.redirects]
}

run "a_redirect_to_a_domain_with_a_path" {
  command = plan

  variables {
    redirects   = { hosts = { "www.example.com" = "example.com/blog" } }
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.redirects]
}

run "a_redirect_of_a_domain_to_nowhere" {
  command = plan

  variables {
    redirects   = { hosts = { "www.example.com" = null } }
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.redirects]
}

run "a_redirect_to_a_domain_that_redirects" {
  command = plan

  variables {
    redirects   = { hosts = { "a.example.com" = "b.example.com", "b.example.com" = "example.com" } }
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.redirects]
}

run "a_redirect_of_a_domain_to_itself" {
  command = plan

  variables {
    redirects   = { hosts = { "www.example.com" = "www.example.com" } }
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.redirects]
}

run "a_redirect_from_a_path_with_a_wildcard" {
  command = plan

  variables {
    redirects = { paths = { "/old/*" = "/new" } }
  }

  expect_failures = [var.redirects]
}

run "a_redirect_from_a_path_without_the_first_slash" {
  command = plan

  variables {
    redirects = { paths = { old = "/new" } }
  }

  expect_failures = [var.redirects]
}

run "a_redirect_from_a_path_with_an_accent" {
  command = plan

  variables {
    redirects = { paths = { "/café" = "/cafe" } }
  }

  expect_failures = [var.redirects]
}

run "a_redirect_to_a_path_without_the_first_slash" {
  command = plan

  variables {
    redirects = { paths = { "/old" = "new" } }
  }

  expect_failures = [var.redirects]
}

run "a_redirect_to_another_redirect" {
  command = plan

  variables {
    redirects = { paths = { "/a" = "/b", "/b" = "/c" } }
  }

  expect_failures = [var.redirects]
}

run "a_redirect_to_another_redirect_with_the_final_slash" {
  command = plan

  variables {
    redirects = { paths = { "/a" = "/b/", "/b" = "/c" } }
  }

  expect_failures = [var.redirects]
}

run "a_redirect_to_itself_with_a_query" {
  command = plan

  variables {
    redirects = { paths = { "/a" = "/a?x=1" } }
  }

  expect_failures = [var.redirects]
}
