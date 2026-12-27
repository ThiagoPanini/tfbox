mock_provider "aws" {
  override_during = plan

  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      id  = "E2EXAMPLE"
      arn = "arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE"
    }
  }
}

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
  }
  default_behavior = { origin = "site" }
}

run "lets_this_distribution_alone_read_the_bucket_and_answers_404_for_a_missing_file" {
  command = plan

  assert {
    condition = jsondecode(output.s3_bucket_policies["site"]) == {
      Version = "2012-10-17"
      Statement = [
        {
          Sid       = "CloudFrontReadsE2EXAMPLE98defd"
          Effect    = "Allow"
          Principal = { Service = "cloudfront.amazonaws.com" }
          Action    = "s3:GetObject"
          Resource  = "arn:aws:s3:::example-site/*"
          Condition = { StringEquals = { "AWS:SourceArn" = "arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE" } }
        },
        {
          Sid       = "CloudFrontListsE2EXAMPLE98defd"
          Effect    = "Allow"
          Principal = { Service = "cloudfront.amazonaws.com" }
          Action    = "s3:ListBucket"
          Resource  = "arn:aws:s3:::example-site"
          Condition = { StringEquals = { "AWS:SourceArn" = "arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE" } }
        },
      ]
    }
    error_message = "The policy must allow this distribution, and no other, to read and list the bucket: ${output.s3_bucket_policies["site"]}"
  }
}

run "reads_only_the_folder_of_the_origin" {
  command = plan

  variables {
    origins = {
      site = { path = "/releases/42", s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
    }
  }

  assert {
    condition     = jsondecode(output.s3_bucket_policies["site"]).Statement[0].Resource == "arn:aws:s3:::example-site/releases/42/*"
    error_message = "The objects outside of the folder must stay unreadable."
  }

  assert {
    condition     = [for origin in aws_cloudfront_distribution.this.origin : origin.origin_path] == ["/releases/42"]
    error_message = "The distribution must ask the bucket for the files of the folder."
  }
}

run "never_repeats_a_statement_id_between_two_origins_of_the_same_bucket" {
  command = plan

  variables {
    origins = {
      site     = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
      releases = { path = "/releases", s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
    }
  }

  assert {
    condition     = [for statement in jsondecode(output.s3_bucket_policies["releases"]).Statement : statement.Sid] == ["CloudFrontReadsE2EXAMPLE02b67c", "CloudFrontListsE2EXAMPLE02b67c"]
    error_message = "The statements of two origins that read the same bucket must join into one policy."
  }
}
