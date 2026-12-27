resource "aws_cloudfront_response_headers_policy" "this" {
  count = var.response_headers == null ? 0 : 1

  name = "${var.name}-headers"

  security_headers_config {
    content_type_options {
      override = true
    }

    frame_options {
      frame_option = var.response_headers.frame_options
      override     = false
    }

    referrer_policy {
      referrer_policy = var.response_headers.referrer_policy
      override        = false
    }

    strict_transport_security {
      access_control_max_age_sec = var.response_headers.hsts.max_age_in_seconds
      include_subdomains         = var.response_headers.hsts.include_subdomains
      preload                    = var.response_headers.hsts.preload
      override                   = false
    }

    dynamic "content_security_policy" {
      for_each = var.response_headers.content_security_policy == null ? [] : [var.response_headers.content_security_policy]

      content {
        content_security_policy = content_security_policy.value
        override                = false
      }
    }
  }

  dynamic "custom_headers_config" {
    for_each = length(var.response_headers.custom) == 0 ? [] : [var.response_headers.custom]

    content {
      dynamic "items" {
        for_each = custom_headers_config.value

        content {
          header   = items.key
          value    = items.value
          override = true
        }
      }
    }
  }

  dynamic "remove_headers_config" {
    for_each = length(var.response_headers.remove) == 0 ? [] : [var.response_headers.remove]

    content {
      dynamic "items" {
        for_each = remove_headers_config.value

        content {
          header = items.value
        }
      }
    }
  }

  # AWS refuses to delete a policy that a path uses: with it, Terraform takes the paths off the policy first.
  lifecycle {
    create_before_destroy = true
  }
}
