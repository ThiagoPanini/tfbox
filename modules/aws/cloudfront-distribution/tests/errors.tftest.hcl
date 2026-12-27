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

run "passes_on_the_errors_of_the_origins_by_default" {
  command = plan

  assert {
    condition     = length(aws_cloudfront_distribution.this.custom_error_response) == 0
    error_message = "Without errors, CloudFront must pass on the errors of the origins."
  }
}

run "answers_an_error_with_a_page_that_keeps_its_code" {
  command = plan

  variables {
    errors = { 404 = { page = "/errors/404.html" } }
  }

  assert {
    condition = (
      length(aws_cloudfront_distribution.this.custom_error_response) == 1 &&
      one(aws_cloudfront_distribution.this.custom_error_response).error_code == 404 &&
      one(aws_cloudfront_distribution.this.custom_error_response).response_page_path == "/errors/404.html" &&
      one(aws_cloudfront_distribution.this.custom_error_response).response_code == 404
    )
    error_message = "The page of an error must keep the code of the error."
  }

  # The provider would send zero.
  assert {
    condition     = one(aws_cloudfront_distribution.this.custom_error_response).error_caching_min_ttl == 10
    error_message = "The time that CloudFront keeps an error must always be written, 10 seconds by default."
  }
}

run "takes_the_code_and_the_cache_time_of_an_error" {
  command = plan

  # A single-page application without a server: the only case where an error may answer 200.
  variables {
    origins   = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } } }
    behaviors = []
    errors = {
      403 = { page = "/404.html", status = 404 }
      404 = { page = "/index.html", status = 200, cache_ttl_in_seconds = 0 }
      503 = { cache_ttl_in_seconds = 60 }
    }
  }

  assert {
    condition = (
      length(aws_cloudfront_distribution.this.custom_error_response) == 3 &&
      one([for response in aws_cloudfront_distribution.this.custom_error_response : response if response.error_code == 403]).response_code == 404 &&
      one([for response in aws_cloudfront_distribution.this.custom_error_response : response if response.error_code == 404]).response_code == 200 &&
      one([for response in aws_cloudfront_distribution.this.custom_error_response : response if response.error_code == 404]).error_caching_min_ttl == 0
    )
    error_message = "status must replace the code of the error, and cache_ttl_in_seconds the 10 seconds."
  }

  # An error without a page only changes how long CloudFront keeps it.
  assert {
    condition = (
      one([for response in aws_cloudfront_distribution.this.custom_error_response : response if response.error_code == 503]).response_page_path == null &&
      one([for response in aws_cloudfront_distribution.this.custom_error_response : response if response.error_code == 503]).response_code == null &&
      one([for response in aws_cloudfront_distribution.this.custom_error_response : response if response.error_code == 503]).error_caching_min_ttl == 60
    )
    error_message = "An error without page must answer as the origin did."
  }
}

# Whoever passes on the variables of their own module sends null for what they did not set.
run "takes_a_null_for_the_default_of_an_error" {
  command = plan

  variables {
    errors = { 404 = { page = "/404.html", status = null, cache_ttl_in_seconds = null } }
  }

  assert {
    condition = (
      one(aws_cloudfront_distribution.this.custom_error_response).response_code == 404 &&
      one(aws_cloudfront_distribution.this.custom_error_response).error_caching_min_ttl == 10
    )
    error_message = "A null attribute of an error must fall back to its default."
  }
}

run "an_error_that_CloudFront_does_not_replace" {
  command = plan

  variables {
    errors = { 418 = { page = "/teapot.html" } }
  }

  expect_failures = [var.errors]
}

run "an_error_page_without_the_first_slash" {
  command = plan

  variables {
    errors = { 404 = { page = "404.html" } }
  }

  expect_failures = [var.errors]
}

run "a_status_without_an_error_page" {
  command = plan

  variables {
    errors = { 404 = { status = 403 } }
  }

  expect_failures = [var.errors]
}

run "a_status_that_CloudFront_does_not_answer" {
  command = plan

  variables {
    errors = { 404 = { page = "/404.html", status = 302 } }
  }

  expect_failures = [var.errors]
}

# The error of an API would become a success.
run "a_success_for_the_error_of_a_server" {
  command = plan

  variables {
    errors = { 404 = { page = "/index.html", status = 200 } }
  }

  expect_failures = [var.errors]
}

run "a_negative_cache_time_of_an_error" {
  command = plan

  variables {
    errors = { 404 = { cache_ttl_in_seconds = -1 } }
  }

  expect_failures = [var.errors]
}

run "a_cache_time_above_a_year" {
  command = plan

  variables {
    errors = { 404 = { cache_ttl_in_seconds = 31536001 } }
  }

  expect_failures = [var.errors]
}
