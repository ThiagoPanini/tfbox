mock_provider "aws" {}

variables {
  domain_name = "example.com"
  zone_ids    = { "example.com" = "Z1" }
}

# The CI never applies this module: AWS only issues a certificate for a registered domain, and the
# tests have none (ADR-0001). What it asks AWS for is only proven here and in plans.py.
run "defaults" {
  command = plan

  assert {
    condition     = aws_acm_certificate.this.domain_name == "example.com" && aws_acm_certificate.this.validation_method == "DNS"
    error_message = "The certificate must be for the given domain, proven by DNS."
  }

  assert {
    condition     = aws_acm_certificate.this.key_algorithm == "RSA_2048"
    error_message = "The key must be the one that every client accepts."
  }

  assert {
    condition     = aws_acm_certificate_validation.this.timeouts.create == "30m"
    error_message = "The apply must wait for the 30 minutes that AWS asks for."
  }

  assert {
    condition     = length(aws_acm_certificate.this.tags) == 0
    error_message = "The certificate must have no tag that was not asked for."
  }

  assert {
    condition     = keys(aws_route53_record.validation) == ["example.com"] && aws_route53_record.validation["example.com"].zone_id == "Z1"
    error_message = "The domain must have its record in the given zone."
  }

  assert {
    condition     = aws_route53_record.validation["example.com"].allow_overwrite
    error_message = "The record must take over the one that another certificate of the domain wrote."
  }

  # Not the type that the certificate returns, which is unknown in a plan: some versions of the
  # provider then recreate the record.
  assert {
    condition     = aws_route53_record.validation["example.com"].type == "CNAME"
    error_message = "The type of the record must be known in the plan."
  }
}

run "passes_on_every_option" {
  command = plan

  variables {
    region           = "us-east-1"
    key_algorithm    = "EC_secp384r1"
    issuance_timeout = "45m"
    tags             = { team = "platform" }
  }

  assert {
    condition     = aws_acm_certificate.this.region == "us-east-1" && aws_acm_certificate_validation.this.region == "us-east-1"
    error_message = "The certificate and the wait must be in the region asked for."
  }

  assert {
    condition     = aws_acm_certificate.this.key_algorithm == "EC_secp384r1" && aws_acm_certificate.this.tags == tomap({ team = "platform" })
    error_message = "The certificate must have the given key and tags."
  }

  assert {
    condition     = aws_acm_certificate_validation.this.timeouts.create == "45m"
    error_message = "The apply must wait for the given time."
  }
}

run "one_record_for_a_domain_and_its_wildcard" {
  command = plan

  variables {
    subject_alternative_names = ["*.example.com", "www.example.com"]
  }

  assert {
    condition     = toset(keys(aws_route53_record.validation)) == toset(["example.com", "www.example.com"])
    error_message = "A domain and its wildcard must share one record."
  }

  assert {
    condition     = aws_acm_certificate.this.subject_alternative_names == toset(["*.example.com", "www.example.com"])
    error_message = "The certificate must have every name, the wildcard too."
  }
}

run "a_wildcard_by_itself_has_a_record" {
  command = plan

  variables {
    domain_name = "*.example.com"
  }

  assert {
    condition     = keys(aws_route53_record.validation) == ["example.com"]
    error_message = "The record of a wildcard is the one of its domain."
  }
}

run "each_name_goes_to_the_closest_zone" {
  command = plan

  # One subdomain with a zone of its own sorts before its parent, and the other after it.
  variables {
    subject_alternative_names = ["www.example.com", "*.app.example.com", "x.app.example.com", "x.shop.example.com", "example.net"]
    zone_ids                  = { "example.com" = "Z1", "app.example.com" = "Z2", "shop.example.com" = "Z3", "example.net" = "Z4" }
  }

  assert {
    condition = { for domain, record in aws_route53_record.validation : domain => record.zone_id } == {
      "example.com"        = "Z1"
      "www.example.com"    = "Z1"
      "app.example.com"    = "Z2"
      "x.app.example.com"  = "Z2"
      "x.shop.example.com" = "Z3"
      "example.net"        = "Z4"
    }
    error_message = "Each name must go to the closest zone."
  }
}

run "no_record_with_the_dns_elsewhere" {
  command = plan

  variables {
    zone_ids = {}
  }

  assert {
    condition     = length(aws_route53_record.validation) == 0 && aws_acm_certificate_validation.this.validation_record_fqdns == null
    error_message = "Without a zone, the module must write no record, and still wait."
  }

  assert {
    condition     = keys(output.validation_records) == ["example.com"]
    error_message = "Whoever writes the records needs them."
  }
}

run "each_record_has_what_acm_asked_for_its_domain" {
  command = plan

  variables {
    subject_alternative_names = ["*.example.com", "www.example.com"]
  }

  override_resource {
    target          = aws_acm_certificate.this
    override_during = plan
    values = {
      arn = "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-2222-3333-4444-555555555555"
      domain_validation_options = [
        { domain_name = "www.example.com", resource_record_name = "_w.www.example.com.", resource_record_type = "CNAME", resource_record_value = "_w.acm-validations.aws." },
        { domain_name = "*.example.com", resource_record_name = "_x.example.com.", resource_record_type = "CNAME", resource_record_value = "_x.acm-validations.aws." },
        { domain_name = "example.com", resource_record_name = "_x.example.com.", resource_record_type = "CNAME", resource_record_value = "_x.acm-validations.aws." },
      ]
    }
  }

  override_resource {
    target          = aws_route53_record.validation
    override_during = plan
    values          = { fqdn = "record.example.com" }
  }

  assert {
    condition = { for domain, record in aws_route53_record.validation : domain => "${record.name} ${record.type} ${one(record.records)}" } == {
      "example.com"     = "_x.example.com. CNAME _x.acm-validations.aws."
      "www.example.com" = "_w.www.example.com. CNAME _w.acm-validations.aws."
    }
    error_message = "Each record must be the one that ACM asked for its own domain."
  }

  assert {
    condition     = aws_acm_certificate_validation.this.validation_record_fqdns == toset(["record.example.com"])
    error_message = "The wait must check that every record was written."
  }

  assert {
    condition     = output.arn == "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-2222-3333-4444-555555555555"
    error_message = "arn must be the one of the certificate."
  }

  assert {
    condition = output.validation_records == {
      "example.com"     = { name = "_x.example.com.", type = "CNAME", value = "_x.acm-validations.aws." }
      "www.example.com" = { name = "_w.www.example.com.", type = "CNAME", value = "_w.acm-validations.aws." }
    }
    error_message = "validation_records must have the records that ACM asked for."
  }
}

run "accepts_a_long_name_after_a_short_one" {
  command = plan

  variables {
    subject_alternative_names = ["a-name-that-has-more-than-sixty-four-characters-in-all.example.com"]
  }

  assert {
    condition     = length(aws_route53_record.validation) == 2
    error_message = "Only the first name is limited to 64 characters."
  }
}

run "the_basic_example_is_accepted" {
  command = plan

  module {
    source = "./examples/basic"
  }

  variables {
    name_prefix = "tfbox-test-12345-1-ac-"
    zone_name   = "example.com"
  }

  assert {
    condition     = keys(output.validation_records) == ["tfbox-test-12345-1-ac-basic.example.com"]
    error_message = "The example must ask for its own domain."
  }
}

run "the_complete_example_is_accepted" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix = "tfbox-test-12345-1-ac-"
    zone_name   = "example.com"
  }

  assert {
    condition     = length(output.validation_records) == 2
    error_message = "The example must have a domain with its wildcard, and another domain."
  }
}

# --- refused in the plan ---

run "rejects_an_upper_case_first_name" {
  command = plan

  variables {
    domain_name = "WWW.example.com"
  }

  expect_failures = [var.domain_name]
}

run "rejects_a_long_first_name" {
  command = plan

  variables {
    domain_name = "a-name-that-has-more-than-sixty-four-characters-in-all.example.com"
  }

  expect_failures = [var.domain_name]
}

run "rejects_a_period_at_the_end" {
  command = plan

  variables {
    subject_alternative_names = ["www.example.com."]
    zone_ids                  = {}
  }

  expect_failures = [var.subject_alternative_names]
}

run "rejects_a_name_of_254_characters" {
  command = plan

  variables {
    # Within the limit of each label, of 63 characters.
    subject_alternative_names = [join(".", concat([for _ in range(121) : "a"], ["examples.com"]))]
    zone_ids                  = {}
  }

  expect_failures = [var.subject_alternative_names]
}

run "rejects_too_many_names" {
  command = plan

  variables {
    subject_alternative_names = [for i in range(100) : "n${i}.example.com"]
  }

  expect_failures = [var.subject_alternative_names]
}

run "rejects_a_name_outside_the_zones" {
  command = plan

  variables {
    subject_alternative_names = ["notexample.com"]
  }

  expect_failures = [var.zone_ids]
}

run "rejects_the_key_that_chrome_will_not_accept" {
  command = plan

  variables {
    key_algorithm = "EC_prime256v1"
  }

  expect_failures = [var.key_algorithm]
}
