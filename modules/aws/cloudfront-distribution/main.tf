/**
 * Creates a CloudFront distribution: one HTTPS address, on your domain or on `cloudfront.net`,
 * that takes each path to its origin, a private S3 bucket, an internal load balancer or a server,
 * such as an API. By default, HTTP is redirected to HTTPS, the answers get the security headers of
 * AWS, an access log goes to CloudWatch Logs, and only the files of a bucket are cached.
 * `response_headers` changes those headers, and `errors` what answers in the place of an error.
 *
 * ```hcl
 * module "zone" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/route53-zone/vX.Y.Z"
 *
 *   name = "example.com"
 * }
 *
 * module "certificate" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/acm-certificate/vX.Y.Z"
 *
 *   region                    = "us-east-1" # the only region that CloudFront reads
 *   domain_name               = "example.com"
 *   subject_alternative_names = ["www.example.com"]
 *   zone_ids                  = { "example.com" = module.zone.zone_id }
 * }
 *
 * module "cdn" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/cloudfront-distribution/vX.Y.Z"
 *
 *   name        = "portal"
 *   aliases     = ["example.com"]
 *   certificate = { arn = module.certificate.arn }
 *   zone_ids    = { "example.com" = module.zone.zone_id }
 *
 *   origins = {
 *     site = { s3 = aws_s3_bucket.site }
 *     app  = { load_balancer = module.load_balancer }
 *     api  = { http = { host = "api.example.com" } }
 *   }
 *
 *   default_behavior = { origin = "site", pages = "directory" }
 *   behaviors = [
 *     { path = "/api/*", origin = "api" },
 *     { path = "/app/*", origin = "app" },
 *   ]
 *
 *   redirects = { hosts = { "www.example.com" = "example.com" } }
 *
 *   tags = { Name = "portal" }
 * }
 *
 * # AWS keeps a single policy per bucket, and whoever owns the bucket writes it.
 * resource "aws_s3_bucket_policy" "site" {
 *   bucket = aws_s3_bucket.site.id
 *   policy = module.cdn.s3_bucket_policies["site"]
 * }
 * ```
 *
 * The bucket stays private: the distribution signs its requests to it, and the policy of the output
 * `s3_bucket_policies` lets only this distribution read it. Without that policy, every request to
 * the bucket answers 403, and the plan does not warn. When a module creates the bucket and writes
 * its policy, give `s3` its `arn` and `bucket_regional_domain_name` one by one: `s3 = module.site`
 * closes a cycle. When `default_behavior` takes the root to a bucket, it answers with `index.html`.
 *
 * Without a domain, the distribution answers at its `cloudfront.net` address alone, the output
 * `dns_name`. A domain of your own, in `aliases`, takes `certificate`, one of AWS Certificate
 * Manager in us-east-1, the only region that CloudFront reads, such as the module
 * `acm-certificate` gives with `region = "us-east-1"`. With `zone_ids`, the module writes the DNS
 * records of each name in its Route 53 zone, such as one of the module `route53-zone`, and
 * `acm-certificate` takes the same map, to prove the domains there. A domain of `redirects.hosts`
 * sends the visitor to another one, with the path and the query string. It is a name of the
 * distribution too: the certificate has to cover it, and `zone_ids` writes its records.
 *
 * The plan reads neither the certificate nor the other distributions, so only the apply fails when
 * the certificate does not cover every name, or when a name already belongs to another
 * distribution.
 *
 * A load balancer stays internal: each distribution creates a private connection of its own to it, a
 * VPC origin, of which AWS takes 25 per account. Several distributions can share one load balancer,
 * whose security group has to let CloudFront in, with a rule that is the same for all of them:
 *
 * ```hcl
 * data "aws_ec2_managed_prefix_list" "cloudfront" {
 *   name = "com.amazonaws.global.cloudfront.origin-facing"
 * }
 *
 * module "load_balancer" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/load-balancer/vX.Y.Z"
 *
 *   # The name, type, subnets and listeners of the load balancer.
 *
 *   security_group = {
 *     vpc_id = var.vpc_id
 *     ingress_rules = {
 *       cloudfront = { ip_protocol = "tcp", from_port = 443, to_port = 443, prefix_list_id = data.aws_ec2_managed_prefix_list.cloudfront.id }
 *     }
 *   }
 * }
 * ```
 *
 * The rule belongs to whoever owns the load balancer, and not to this module: two distributions would
 * write the same rule, which AWS refuses. The list counts as 55 of the 60 rules that a security group
 * takes, so it fits for one port only, the one of the listener that the distribution reaches.
 *
 * Over HTTPS, the default, the load balancer receives the `Host` that the visitor asked for, so the
 * distribution takes `aliases`, and the load balancer a certificate that covers them, in its own
 * region: no certificate covers the name that AWS gives to a load balancer. It is a second
 * certificate, besides the one of us-east-1: another instance of `acm-certificate`, without
 * `region`, whose ARN goes to the `https.certificate_arn` of the load balancer.
 * `protocol = "http"` reaches a load balancer that has no certificate.
 *
 * The VPC needs an internet gateway attached, even without a route to it, and VPC Block Public Access
 * turned off. The load balancer needs a security group and private subnets with a free IPv4 address,
 * none in an availability zone where CloudFront has no private connection, such as use1-az3 and cac1-az3
 * ([list](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html#vpc-origins-supported-regions)).
 * WebSocket goes through, and gRPC does not.
 *
 * A VPC origin takes 4 to 15 minutes to be created, and the apply waits for it, even with
 * `wait_for_deployment = false`. A change of the load balancer, port or protocol of an origin creates
 * another one, moves the distribution to it and only then deletes the old one, in a single apply,
 * which AWS would refuse as a change in place. To replace the load balancer itself, give the new one
 * another name: it is created before the old one is deleted, as its VPC origin is.
 *
 * When a VPC origin fails to be created, it stays in the account as Failed, with its name taken, and
 * the next apply fails with `EntityAlreadyExists`: delete it, in the CloudFront console, and apply
 * again a few minutes later. Undoing a change right away can meet the same error, because the name
 * goes back to what it was.
 *
 * A bucket is cached, and a load balancer or a server is not, nor is a path of a bucket that has
 * `viewer_request`, `trusted_key_group_ids` or `strip_prefix` (see `cache` in `default_behavior`).
 * CloudFront keeps each answer by the address that goes to the origin, after any rewrite, so paths
 * that ask for the same address share the copy. A file that the bucket sends without
 * `Cache-Control`, an HTML page included, stays for up to 24 hours in the edge locations. Publish
 * the pages with `Cache-Control: no-cache`, or clear the cache after publishing, with
 * `aws cloudfront create-invalidation` and the output `id`.
 *
 * A path may do more than send each request to its origin: `pages` finds the file of an address in
 * a bucket, `trailing_slash` settles its final `/`, `strip_prefix` takes off the prefix of the path,
 * `viewer_request` and `viewer_response` run your code, and `redirects` sends old paths, and whole
 * domains, to new ones. On a request, a path has one CloudFront Function, which redirects, then
 * runs your code, then rewrites the address. A path that asks for none of this has no function,
 * unless `redirects` is set: then the paths that only redirect share one.
 *
 * A server stays open on its own address. To close an API to whoever does not come through the
 * distribution, send it a secret in the `headers` of its origin, and check it there, such as in an
 * authorizer.
 *
 * The module creates no web ACL, which has its own lifecycle and charge: `web_acl` attaches one of
 * AWS WAF by its ARN, and without it there is none.
 *
 * What may surprise:
 *
 * - An error page of `errors` is for every origin: a 404 of an API answers with the 404 page of the
 *   site too.
 * - An origin that reads an output of this module closes a cycle, such as an API that puts the
 *   address of the distribution in its CORS: give it the domain name as text. A service behind a
 *   load balancer can read the output, because the origin is the load balancer.
 * - `/api/*` does not take `/api`, which needs a path of its own.
 * - A change to one origin may make the plan show every origin as removed and added again, because
 *   the provider keeps them in a set
 *   ([#38092](https://github.com/hashicorp/terraform-provider-aws/issues/38092)). The distribution
 *   changes in place.
 * - Security Hub raises the control CloudFront.5 with the access log on too, because it only sees
 *   the older kind of log
 *   ([controls](https://docs.aws.amazon.com/securityhub/latest/userguide/cloudfront-controls.html)).
 * - With `depends_on` on the `module` block, the plan may not know the origins, and the apply may
 *   fail with "Provider produced inconsistent final plan".
 * - On the `cloudfront.net` address, AWS accepts TLS 1.0 from the visitor, and no setting changes
 *   that.
 *
 * A new distribution takes 3 to 5 minutes to reach every edge location, and a change up to 3: the
 * apply waits, unless `wait_for_deployment` is false. CloudFront only gives a distribution an ID,
 * so set the tag `Name` in `tags` to tell it apart.
 *
 * At the pay-as-you-go prices, the first 1 TB sent to visitors, the first 10 million requests and
 * the first 2 million runs of a function that an account serves each month are free, and nothing
 * caps what a month costs. With `redirects`, every request runs a function. CloudWatch Logs
 * charges for the access log, and AWS charges a web ACL, Origin Shield and `detailed_metrics`
 * apart.
 *
 * A flat-rate pricing plan, which you subscribe to outside of the module, requires a web ACL: give
 * its ARN to `web_acl`, or the next apply tries to detach it. It also keeps `price_class` at
 * `PriceClass_All` and covers a single root domain, so a redirect from an old domain of another
 * root does not fit in it. The free plan takes no access log, KeyValueStore or cache tags, and
 * neither it nor Pro takes a policy of your own, such as the one of `response_headers`, or a load
 * balancer as an origin.
 */

locals {
  security_headers_policy_id = "67f7725c-6f97-4210-82d7-5512b31e9d03" # SecurityHeadersPolicy

  # The function that each path calls on the request: its own, that of the paths that only redirect, or none.
  request_function_of = {
    for key in keys(local.raw_behaviors) : key => contains(keys(local.own_functions), key) ? key : local.redirecting ? "redirects" : null
  }

  behaviors = {
    for key, behavior in local.raw_behaviors : key => merge(behavior, {
      cache_policy_id          = coalesce(behavior.cache_policy_id, local.cache_policies[local.caches[key]])
      origin_request_policy_id = try(coalesce(behavior.origin_request_policy_id, local.forwarded[key]), null)
      response_headers_policy_id = coalesce(
        behavior.response_headers_policy_id,
        one(aws_cloudfront_response_headers_policy.this[*].id),
        local.security_headers_policy_id,
      )
      methods = coalesce(behavior.allowed_methods, local.origins[behavior.origin].type == "s3" ? ["GET", "HEAD"] : ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"])
      functions = merge(
        local.request_function_of[key] == null ? {} : { "viewer-request" = aws_cloudfront_function.request[local.request_function_of[key]].arn },
        behavior.viewer_response == null ? {} : { "viewer-response" = aws_cloudfront_function.response[key].arn },
      )
    })
  }
  # CloudFront keeps each answer by the address after the rewrite, without the path that took the request or its
  # origin: paths that ask for the same address share the copy. So a path that checks who asks, with code or a signed
  # link, and a path that strips its prefix are not cached by default.
  caches = {
    for key, behavior in local.raw_behaviors : key => coalesce(behavior.cache, (
      local.origins[behavior.origin].type == "s3" && behavior.viewer_request == null && length(behavior.trusted_key_group_ids) == 0 && !behavior.strip_prefix
    ) ? "optimized" : "disabled")
  }
  # A cache that ignores the cookies must not send them to the origin, or the answer to one visitor would be served to
  # another. So only the Host goes along with "optimized", and with a policy of the caller, which the module cannot read.
  forwarded = {
    for key, behavior in local.raw_behaviors : key => (
      local.origins[behavior.origin].type == "s3" ? null :
      local.caches[key] == "optimized" || behavior.cache_policy_id != null ? (local.origins[behavior.origin].forward_host ? local.origin_request_policies.host_only : null) :
      local.origins[behavior.origin].forward_host ? local.origin_request_policies.all_viewer : local.origin_request_policies.all_viewer_except_host
    )
  }

  # On a path "/p/*", "remove" redirects "/p/" to "/p", which the path does not take. CloudFront gives "/p" to the first
  # path of behaviors that matches it, or else to default_behavior: one that adds the slash redirects back, in a loop.
  slash_removals = [
    for behavior in var.behaviors : {
      path = behavior.path
      root = trimsuffix(behavior.path, "/*")
      taker = concat(
        [
          for other in var.behaviors : { name = "the path \"${other.path}\"", trailing_slash = other.trailing_slash }
          if can(regex("^${replace(replace(replace(other.path, "/([.+$])/", "\\$1"), "*", ".*"), "?", "[^*]")}$", trimsuffix(behavior.path, "/*")))
        ],
        [{ name = "default_behavior", trailing_slash = var.default_behavior.trailing_slash }],
      )[0]
    } if behavior.trailing_slash == "remove"
  ]
  # An address of redirects.paths answers before any rule of the slash, with the final slash and without it.
  slash_loops = [
    for removal in local.slash_removals : removal if removal.taker.trailing_slash == "add" &&
    !contains(keys(var.redirects.paths), removal.root) && !contains(keys(var.redirects.paths), "${removal.root}/")
  ]
}

resource "aws_cloudfront_distribution" "this" {
  enabled             = var.enabled
  comment             = coalesce(var.description, var.name)
  aliases             = local.hosts
  default_root_object = local.origins[var.default_behavior.origin].type == "s3" ? "index.html" : null
  http_version        = var.http_version
  is_ipv6_enabled     = var.ipv6
  price_class         = var.price_class
  web_acl_id          = var.web_acl == null ? null : var.web_acl.arn
  wait_for_deployment = var.wait_for_deployment
  tags                = var.tags

  dynamic "origin" {
    for_each = local.origins

    content {
      origin_id                   = origin.key
      domain_name                 = origin.value.type == "s3" ? origin.value.s3.bucket_regional_domain_name : origin.value.type == "load_balancer" ? origin.value.load_balancer.dns_name : origin.value.http.host
      origin_path                 = origin.value.path
      origin_access_control_id    = origin.value.type == "s3" ? aws_cloudfront_origin_access_control.this[origin.key].id : null
      connection_attempts         = origin.value.connection_attempts
      connection_timeout          = origin.value.connection_timeout_in_seconds
      response_completion_timeout = origin.value.total_timeout_in_seconds

      dynamic "custom_header" {
        for_each = origin.value.headers

        content {
          name  = custom_header.key
          value = custom_header.value
        }
      }

      dynamic "custom_origin_config" {
        for_each = origin.value.type == "http" ? [origin.value] : []

        content {
          http_port                = custom_origin_config.value.protocol == "http" ? coalesce(custom_origin_config.value.port, 80) : 80
          https_port               = custom_origin_config.value.protocol == "https" ? coalesce(custom_origin_config.value.port, 443) : 443
          origin_protocol_policy   = "${custom_origin_config.value.protocol}-only"
          origin_ssl_protocols     = ["TLSv1.2"]
          origin_read_timeout      = coalesce(custom_origin_config.value.timeout_in_seconds, 30)
          origin_keepalive_timeout = coalesce(custom_origin_config.value.keepalive_timeout_in_seconds, 5)
        }
      }

      dynamic "vpc_origin_config" {
        for_each = origin.value.type == "load_balancer" ? [origin.value] : []

        content {
          vpc_origin_id            = aws_cloudfront_vpc_origin.this[origin.key].id
          origin_read_timeout      = coalesce(vpc_origin_config.value.timeout_in_seconds, 30)
          origin_keepalive_timeout = coalesce(vpc_origin_config.value.keepalive_timeout_in_seconds, 5)
        }
      }

      # Written only when it is on: AWS drops the block that is off, and every plan would add it again.
      dynamic "origin_shield" {
        for_each = origin.value.shield_region == null ? [] : [origin.value.shield_region]

        content {
          enabled              = true
          origin_shield_region = origin_shield.value
        }
      }
    }
  }

  default_cache_behavior {
    target_origin_id           = local.behaviors.default.origin
    viewer_protocol_policy     = local.behaviors.default.https_only ? "https-only" : "redirect-to-https"
    allowed_methods            = local.behaviors.default.methods
    cached_methods             = ["GET", "HEAD"]
    compress                   = local.behaviors.default.compress
    cache_policy_id            = local.behaviors.default.cache_policy_id
    origin_request_policy_id   = local.behaviors.default.origin_request_policy_id
    response_headers_policy_id = local.behaviors.default.response_headers_policy_id
    # Always written, here and on every path: without the empty list, the provider keeps the key groups of before.
    trusted_key_groups = local.behaviors.default.trusted_key_group_ids

    dynamic "function_association" {
      for_each = local.behaviors.default.functions

      content {
        event_type   = function_association.key
        function_arn = function_association.value
      }
    }

    # Always written: a behavior without it would inherit the one of the item that had its position in the list.
    grpc_config {
      enabled = false
    }
  }

  dynamic "ordered_cache_behavior" {
    for_each = [for key in local.behavior_keys : local.behaviors[key]]

    content {
      path_pattern               = ordered_cache_behavior.value.path
      target_origin_id           = ordered_cache_behavior.value.origin
      viewer_protocol_policy     = ordered_cache_behavior.value.https_only ? "https-only" : "redirect-to-https"
      allowed_methods            = ordered_cache_behavior.value.methods
      cached_methods             = ["GET", "HEAD"]
      compress                   = ordered_cache_behavior.value.compress
      cache_policy_id            = ordered_cache_behavior.value.cache_policy_id
      origin_request_policy_id   = ordered_cache_behavior.value.origin_request_policy_id
      response_headers_policy_id = ordered_cache_behavior.value.response_headers_policy_id
      trusted_key_groups         = ordered_cache_behavior.value.trusted_key_group_ids

      dynamic "function_association" {
        for_each = ordered_cache_behavior.value.functions

        content {
          event_type   = function_association.key
          function_arn = function_association.value
        }
      }

      grpc_config {
        enabled = false
      }
    }
  }

  dynamic "custom_error_response" {
    for_each = var.errors

    content {
      error_code         = custom_error_response.key
      response_page_path = custom_error_response.value.page
      response_code      = custom_error_response.value.page == null ? null : coalesce(custom_error_response.value.status, tonumber(custom_error_response.key))
      # Always written: the provider would send zero.
      error_caching_min_ttl = custom_error_response.value.cache_ttl_in_seconds
    }
  }

  dynamic "cache_tag_config" {
    for_each = var.cache_tag_header == null ? [] : [var.cache_tag_header]

    content {
      header_name = lower(cache_tag_config.value)
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = var.geo_restriction == null ? "none" : length(var.geo_restriction.allow) > 0 ? "whitelist" : "blacklist"
      # Always written: without the empty list, the provider keeps the countries of before.
      locations = var.geo_restriction == null ? [] : setunion(var.geo_restriction.allow, var.geo_restriction.deny)
    }
  }

  # With the certificate of CloudFront, AWS imposes TLSv1, and any other value would come back on every plan. So
  # without a certificate, the module writes no TLS setting.
  viewer_certificate {
    cloudfront_default_certificate = var.certificate == null
    acm_certificate_arn            = var.certificate == null ? null : var.certificate.arn
    ssl_support_method             = var.certificate == null ? null : "sni-only"
    minimum_protocol_version       = var.certificate == null ? null : var.certificate.minimum_tls_version
  }

  # Here, and not in a validation of behaviors: the message names the paths, and a local made from a variable closes a
  # cycle with its validations.
  lifecycle {
    precondition {
      condition     = length(local.slash_loops) == 0
      error_message = "behaviors[*].trailing_slash = \"remove\" would redirect in a loop: ${join("; ", [for loop in local.slash_loops : "the path \"${loop.path}\" sends \"${loop.root}/\" to \"${loop.root}\", and ${loop.taker.name}, with trailing_slash = \"add\", sends it back"])}. Set the same trailing_slash, \"add\" or \"remove\", on the two paths of each loop."
    }
  }
}

resource "aws_cloudfront_monitoring_subscription" "this" {
  count = var.detailed_metrics ? 1 : 0

  distribution_id = aws_cloudfront_distribution.this.id

  monitoring_subscription {
    realtime_metrics_subscription_config {
      realtime_metrics_subscription_status = "Enabled"
    }
  }
}
