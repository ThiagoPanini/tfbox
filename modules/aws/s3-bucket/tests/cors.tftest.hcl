mock_provider "aws" {}

variables {
  name = "photos"
}

run "has_no_cors_rule_by_default" {
  command = plan

  assert {
    condition     = length(aws_s3_bucket_cors_configuration.this) == 0
    error_message = "No other site may use the bucket from a browser by default."
  }
}

run "accepts_the_browser_of_another_site" {
  command = plan

  variables {
    cors_rules = {
      app = { allowed_origins = ["https://app.example.com"], allowed_methods = ["PUT", "GET"] }
    }
  }

  assert {
    condition = jsonencode(aws_s3_bucket_cors_configuration.this[0].cors_rule) == jsonencode([{
      allowed_headers = ["*"]
      allowed_methods = ["GET", "PUT"]
      allowed_origins = ["https://app.example.com"]
      expose_headers  = []
      id              = "app"
      max_age_seconds = 3600
    }])
    error_message = "The rule must carry its name, the given origins and methods, any header and an hour of cache."
  }
}

run "takes_every_option_of_a_cors_rule" {
  command = plan

  variables {
    cors_rules = {
      app = {
        allowed_origins = ["https://*.example.com"]
        allowed_methods = ["PUT"]
        allowed_headers = ["Content-Type"]
        expose_headers  = ["ETag"]
        max_age_seconds = 0
      }
      site = { allowed_origins = ["*"], allowed_methods = ["GET", "HEAD"] }
    }
  }

  assert {
    condition     = toset(aws_s3_bucket_cors_configuration.this[0].cors_rule[*].id) == toset(["app", "site"])
    error_message = "Each entry must be a rule."
  }

  assert {
    condition = one([
      for rule in aws_s3_bucket_cors_configuration.this[0].cors_rule :
      rule.allowed_headers == toset(["Content-Type"]) && rule.expose_headers == toset(["ETag"]) && rule.max_age_seconds == 0 if rule.id == "app"
    ])
    error_message = "The given options must replace the defaults."
  }
}

run "refuses_a_cors_method_that_s3_does_not_take" {
  command = plan

  variables {
    cors_rules = {
      app = { allowed_origins = ["https://app.example.com"], allowed_methods = ["GET", "OPTIONS"] }
    }
  }

  expect_failures = [var.cors_rules]
}

run "refuses_a_cors_origin_with_a_slash_at_the_end" {
  command = plan

  variables {
    cors_rules = {
      app = { allowed_origins = ["https://app.example.com/"], allowed_methods = ["GET"] }
    }
  }

  expect_failures = [var.cors_rules]
}

run "refuses_a_cors_rule_without_a_method" {
  command = plan

  variables {
    cors_rules = {
      app = { allowed_origins = ["https://app.example.com"], allowed_methods = [] }
    }
  }

  expect_failures = [var.cors_rules]
}

run "refuses_a_cors_rule_without_an_origin" {
  command = plan

  variables {
    cors_rules = {
      app = { allowed_origins = [], allowed_methods = ["GET"] }
    }
  }

  expect_failures = [var.cors_rules]
}
