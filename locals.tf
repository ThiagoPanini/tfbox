locals {
  # The managed policies have fixed, documented IDs. A data source would call AWS on every plan.
  # The cache policies, by the value of cache that picks each one.
  cache_policies = {
    optimized = "658327ea-f89d-4fab-a63d-7e88639e58f6" # CachingOptimized
    disabled  = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" # CachingDisabled
    origin    = "4cc15a8a-d715-48a4-82b8-cc0b614638fe" # UseOriginCacheControlHeaders-QueryStrings
  }
  origin_request_policies = {
    all_viewer                = "216adef6-5c7f-47e4-b989-5492eafa07d3" # AllViewer
    all_viewer_and_cloudfront = "33f36d7e-f396-46d9-90e0-52428a34d9dc" # AllViewerAndCloudFrontHeaders-2022-06
    all_viewer_except_host    = "b689b0a8-53d0-40ab-baf2-68738e2966ac" # AllViewerExceptHostHeader
    host_only                 = "bf0718e1-ba1e-49d1-88b1-f726733018ae" # HostHeaderOnly
  }

  # A domain that only redirects also has to reach the distribution.
  hosts = setunion(var.aliases, keys(var.redirects.hosts))

  origins = {
    for key, origin in var.origins : key => merge(origin, {
      type         = origin.s3 != null ? "s3" : origin.load_balancer != null ? "load_balancer" : "http"
      protocol     = coalesce(origin.protocol, "https")
      forward_host = origin.s3 != null ? false : coalesce(origin.forward_host, origin.load_balancer != null)
    })
  }

  # One key per path, which does not move when the list is reordered.
  behavior_keys = [
    for behavior in var.behaviors :
    trimprefix("${trim(substr(trim(replace(lower(behavior.path), "/[^0-9a-z]+/", "-"), "-"), 0, 9), "-")}-${substr(md5(behavior.path), 0, 4)}", "-")
  ]
  raw_behaviors = merge(
    { default = merge(var.default_behavior, { path = null, strip_prefix = false }) },
    { for index, behavior in var.behaviors : local.behavior_keys[index] => behavior },
  )

  # What the paths that ask for something do on the request. The others only redirect, or have no function.
  own_functions = {
    for key, behavior in local.raw_behaviors : key => {
      pages          = behavior.pages
      trailing_slash = behavior.trailing_slash
      strip_prefix   = behavior.strip_prefix ? trimsuffix(behavior.path, "/*") : null
      # The application of a path is the index.html of its folder. That of default_behavior, or of a path that strips
      # its prefix, is the one of the origin.
      spa_index       = behavior.pages != "spa" ? null : behavior.path == null || behavior.strip_prefix ? "/index.html" : "${trimsuffix(behavior.path, "*")}index.html"
      code            = behavior.viewer_request == null ? null : behavior.viewer_request.code
      key_value_store = behavior.viewer_request == null ? null : behavior.viewer_request.key_value_store
    } if behavior.pages != null || behavior.trailing_slash != null || behavior.strip_prefix || behavior.viewer_request != null
  }
  redirecting = length(var.redirects.hosts) + length(var.redirects.paths) > 0
}
