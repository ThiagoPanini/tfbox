# The zones of the examples end in .test, a domain that is reserved for tests and belongs to nobody.
locals {
  domain    = "${var.name_prefix}complete.test"
  subdomain = "${var.name_prefix}child.${local.domain}"
}

module "zone" {
  source = "../../"

  name    = local.domain
  comment = "Public zone of the complete example"

  records = {
    # One record for every application behind a load balancer, so that a new one changes nothing
    # here.
    applications = { name = "*.apps.${local.domain}", type = "A", values = ["192.0.2.10"] }

    # The root takes no CNAME: an alias points it at an AWS resource. For a load balancer of the
    # load-balancer module, pass its outputs dns_name and zone_id.
    root = {
      name = local.domain
      type = "A"
      alias = {
        dns_name               = aws_s3_bucket_website_configuration.website.website_domain
        zone_id                = aws_s3_bucket.website.hosted_zone_id
        evaluate_target_health = true
      }
    }

    mail = { name = local.domain, type = "MX", values = ["10 mail.example.com"] }

    # Every text of a name goes in one item.
    texts = { name = local.domain, type = "TXT", values = ["v=spf1 -all", "example-verification=tfbox"] }

    # A DKIM key longer than one string of DNS takes, which the module splits. It is not a real one.
    dkim = {
      name   = "mail._domainkey.${local.domain}"
      type   = "TXT"
      values = ["v=DKIM1; k=rsa; p=${join("", [for _ in range(12) : "AbCdEfGhIjKlMnOpQrStUvWxYz012345"])}"]
    }

    # Only Amazon issues certificates for this domain and for its subdomains.
    certificate_authorities = { name = local.domain, type = "CAA", values = ["0 issue \"amazon.com\""] }

    # Delegates the subdomain to the zone below.
    delegation = { name = local.subdomain, type = "NS", ttl = 172800, values = module.subdomain.name_servers }
  }

  query_log = { retention_in_days = 7 }

  tags = { example = "complete" }
}

module "subdomain" {
  source = "../../"

  name = local.subdomain
}

# Only so that the alias of the root has an AWS resource to point at: no site answers there. S3
# picks the bucket by the host name of a request, and this one is not named as the record.
# trivy:ignore:AWS-0132 -- the bucket never holds an object, and a key of ours would have to exist beforehand
resource "aws_s3_bucket" "website" {
  bucket = "${var.name_prefix}complete"
}

resource "aws_s3_bucket_public_access_block" "website" {
  bucket = aws_s3_bucket.website.bucket

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_website_configuration" "website" {
  bucket = aws_s3_bucket.website.bucket

  index_document {
    suffix = "index.html"
  }
}
