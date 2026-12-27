locals {
  request_functions = merge(
    # The paths that only redirect share one function.
    local.redirecting && length(local.own_functions) < length(local.raw_behaviors) ? {
      redirects = { pages = null, trailing_slash = null, strip_prefix = null, spa_index = null, code = null, key_value_store = null }
    } : {},
    local.own_functions,
  )
  response_functions = { for key, behavior in local.raw_behaviors : key => behavior.viewer_response if behavior.viewer_response != null }

  # An import is only accepted at the top of the file: it leaves the code of the caller and goes there.
  import_line = "(?m)^import\\s[^\\n]+$"

  request_code = {
    for key, function in local.request_functions : key => templatefile("${path.module}/viewer-request.js.tftpl", {
      imports        = function.code == null ? [] : regexall(local.import_line, function.code)
      code           = function.code == null ? null : replace(function.code, "/${local.import_line}/", "")
      hosts          = var.redirects.hosts
      paths          = var.redirects.paths
      pages          = function.pages
      trailing_slash = function.trailing_slash
      strip_prefix   = function.strip_prefix
      spa_index      = function.spa_index
    })
  }

  # CloudFront limits a function in bytes, and length() counts characters. A response function is under "<key>-response".
  function_bytes = {
    for key, code in merge(local.request_code, { for key, function in local.response_functions : "${key}-response" => function.code }) :
    key => length(base64encode(code)) / 4 * 3 - length(regexall("=", base64encode(code)))
  }
}

resource "aws_cloudfront_function" "request" {
  for_each = local.request_functions

  name                         = "${var.name}-${each.key}"
  comment                      = "Viewer request of the distribution ${var.name}"
  runtime                      = "cloudfront-js-2.0"
  code                         = local.request_code[each.key]
  publish                      = true
  key_value_store_associations = each.value.key_value_store == null ? null : [each.value.key_value_store.arn]
  tags                         = var.tags

  lifecycle {
    # AWS refuses to delete a function that a path still calls: it goes after the distribution has changed.
    create_before_destroy = true

    precondition {
      condition     = local.function_bytes[each.key] <= 10240
      error_message = "The function ${var.name}-${each.key} has ${local.function_bytes[each.key]} bytes, and CloudFront takes up to 10240. Shorten redirects or the code of viewer_request, or keep the data in a key value store."
    }
  }
}

resource "aws_cloudfront_function" "response" {
  for_each = local.response_functions

  name                         = "${var.name}-${each.key}-response"
  comment                      = "Viewer response of the distribution ${var.name}"
  runtime                      = "cloudfront-js-2.0"
  code                         = each.value.code
  publish                      = true
  key_value_store_associations = each.value.key_value_store == null ? null : [each.value.key_value_store.arn]
  tags                         = var.tags

  lifecycle {
    create_before_destroy = true

    precondition {
      condition     = local.function_bytes["${each.key}-response"] <= 10240
      error_message = "The function ${var.name}-${each.key}-response has ${local.function_bytes["${each.key}-response"]} bytes, and CloudFront takes up to 10240. Shorten the code of viewer_response, or keep the data in a key value store."
    }
  }
}
