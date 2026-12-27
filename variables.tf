locals {
  # The managed origin request policies that send the Host of the visitor to the origin, and those that send its cookies.
  host_forwarding_policies = [
    local.origin_request_policies.all_viewer,
    local.origin_request_policies.all_viewer_and_cloudfront,
    local.origin_request_policies.host_only,
  ]
  cookie_forwarding_policies = [
    local.origin_request_policies.all_viewer,
    local.origin_request_policies.all_viewer_and_cloudfront,
    local.origin_request_policies.all_viewer_except_host,
  ]
  # The declaration of the handler that the module wraps in the code of a function.
  handler_declaration = "(?m)^\\s*(async\\s+)?function\\s+handler\\s*\\("
}

variable "name" {
  description = "Name of the distribution, from 1 to 40 letters, digits, hyphens and underscores, unique in the account: the names of what the module creates come from it. Changing it replaces the access log group, and the logs in it are deleted."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z_-]{1,40}$", var.name))
    error_message = "name must have from 1 to 40 characters, only letters, digits, hyphens and underscores."
  }
}

variable "description" {
  description = "Comment of the distribution, which the CloudFront console shows, of up to 128 characters. Null uses name."
  type        = string
  default     = null

  validation {
    condition     = var.description == null ? true : length(var.description) >= 1 && length(var.description) <= 128
    error_message = "description must have from 1 to 128 characters."
  }
}

variable "enabled" {
  description = "Whether the distribution answers. False takes it off the air without deleting it."
  type        = bool
  default     = true
  nullable    = false
}

variable "origins" {
  description = <<-EOT
    Where the content comes from, by name. The name is what `default_behavior` and `behaviors` point at, and the ID of the origin in the distribution: from 1 to 18 letters, digits, hyphens and underscores. Each item takes exactly one of `s3`, `load_balancer` and `http`.

    - `s3`: private S3 bucket, as `{ arn, bucket_regional_domain_name }`, two attributes of `aws_s3_bucket`, which can be passed whole. The distribution signs its requests, and the bucket stays private: write its policy with the output `s3_bucket_policies`. The website endpoint of a bucket is not taken.
    - `load_balancer`: internal Application or Network Load Balancer, as `{ arn, dns_name }`, two attributes of `aws_lb`: the whole resource, or the outputs of the module `load-balancer`, can be passed as they are. `dns_name` goes without scheme, port or path. The distribution reaches the load balancer through a private connection of its own, a VPC origin named `<name>-<origin>-<hash>`, and the security group of the load balancer has to let CloudFront in, as the introduction of the module shows. Over HTTPS, the default, it also needs `aliases`, and a certificate of its own, in its region, that covers them. A change of `arn`, `port` or `protocol` creates another VPC origin, which takes the place of the old one in the same apply.
    - `http`: server reached by its domain name, such as an API, another site or a public load balancer, as `{ host }`, without scheme, port or path.
    - `path`: folder of the origin that the distribution serves, such as `/releases/42`, with a slash at the start and none at the end. It goes before the path of the request.
    - `protocol`: `https`, the default, with TLS 1.2, or `http`, for a load balancer or a server without HTTPS. Not for a bucket.
    - `port`: 443 by default, or 80 with `protocol = "http"`: 80, 443 or from 1024 to 65535. Not for a bucket.
    - `forward_host`: whether the origin receives the `Host` that the visitor asked for, in place of its own domain name, `true` by default for a load balancer and `false` for `http`. The certificate of an HTTPS origin then has to cover the domain of the visitor or its own, so a load balancer over HTTPS takes only `true`: no certificate covers the name that AWS gives to it. Leave it `false` for a server that refuses a `Host` it does not know, such as an API of API Gateway. Not for a bucket.
    - `headers`: headers that the distribution adds to each request to the origin, by name, such as a secret that the origin checks to refuse whoever did not come through the distribution. The module only sends the value that it receives, which stays in the state. The names that CloudFront keeps to itself, such as `Host`, `Cookie` and `Cache-Control`, are refused. A `sensitive` value makes the plan hide every origin, because the provider keeps them in a set.
    - `timeout_in_seconds`: wait for the answer of the origin, and between its packets, from 1 to 120, 30 by default. Not for a bucket.
    - `keepalive_timeout_in_seconds`: how long an idle connection to the origin stays open, from 1 to 300, 5 by default. Not for a bucket.
    - `total_timeout_in_seconds`: ceiling of a whole request to the origin, attempts included, not less than `timeout_in_seconds`. None by default.
    - `connection_attempts`: attempts to connect, from 1 to 3, 3 by default.
    - `connection_timeout_in_seconds`: wait for each attempt to connect, from 1 to 10, 10 by default.
    - `shield_region`: region of Origin Shield, one more cache in front of the origin, such as `us-east-1`, which AWS charges apart. None by default.
  EOT
  type = map(object({
    s3 = optional(object({
      arn                         = string
      bucket_regional_domain_name = string
    }))
    load_balancer = optional(object({
      arn      = string
      dns_name = string
    }))
    http = optional(object({
      host = string
    }))
    path                          = optional(string)
    protocol                      = optional(string)
    port                          = optional(number)
    forward_host                  = optional(bool)
    headers                       = optional(map(string), {})
    timeout_in_seconds            = optional(number)
    keepalive_timeout_in_seconds  = optional(number)
    total_timeout_in_seconds      = optional(number)
    connection_attempts           = optional(number, 3)
    connection_timeout_in_seconds = optional(number, 10)
    shield_region                 = optional(string)
  }))
  nullable = false

  validation {
    condition     = alltrue([for key in keys(var.origins) : can(regex("^[0-9A-Za-z_-]{1,18}$", key))])
    error_message = "origins must have only keys from 1 to 18 characters, with letters, digits, hyphens and underscores."
  }

  # AWS takes an origin without a type for a bucket.
  validation {
    condition = alltrue([
      for origin in var.origins : length([for type in [origin.s3 != null, origin.load_balancer != null, origin.http != null] : type if type]) == 1
    ])
    error_message = "origins[*] must have exactly one of s3, load_balancer and http."
  }

  validation {
    condition = alltrue([
      for origin in var.origins : origin.s3 == null ? true : can(regex("^arn:aws[a-z-]*:s3:::[0-9A-Za-z._-]+$", origin.s3.arn))
    ])
    error_message = "origins[*].s3.arn must be the ARN of a bucket, without a path."
  }

  validation {
    condition = alltrue([
      for origin in var.origins : origin.s3 == null ? true : can(regex("^[0-9a-z._-]+\\.s3\\.[a-z0-9-]+\\.amazonaws\\.com(\\.cn)?$", origin.s3.bucket_regional_domain_name))
    ])
    error_message = "origins[*].s3.bucket_regional_domain_name must be the regional domain name of the bucket, such as site.s3.ca-central-1.amazonaws.com, and not its website endpoint."
  }

  # CloudFront has no private connection to a Gateway Load Balancer.
  validation {
    condition = alltrue([
      for origin in var.origins : origin.load_balancer == null ? true : can(regex("^arn:aws[a-z-]*:elasticloadbalancing:[a-z0-9-]+:[0-9]{12}:loadbalancer/(app|net)/.+$", origin.load_balancer.arn))
    ])
    error_message = "origins[*].load_balancer.arn must be the ARN of an Application or a Network Load Balancer."
  }

  validation {
    condition = alltrue([
      for origin in var.origins : origin.load_balancer == null ? true : can(regex("^[0-9A-Za-z-]+(\\.[0-9A-Za-z-]+)+$", origin.load_balancer.dns_name))
    ])
    error_message = "origins[*].load_balancer.dns_name must be a domain name, without scheme, port or path."
  }

  validation {
    condition = alltrue([
      for origin in var.origins : origin.http == null ? true : can(regex("^[0-9A-Za-z-]+(\\.[0-9A-Za-z-]+)+$", origin.http.host))
    ])
    error_message = "origins[*].http.host must be a domain name, without scheme, port or path."
  }

  validation {
    condition     = alltrue([for origin in var.origins : origin.path == null ? true : can(regex("^/[^?#*]*[^/?#*]$", origin.path))])
    error_message = "origins[*].path must start with a slash and must not end with one."
  }

  validation {
    condition     = alltrue([for origin in var.origins : origin.protocol == null ? true : contains(["https", "http"], origin.protocol)])
    error_message = "origins[*].protocol must be \"https\" or \"http\"."
  }

  validation {
    condition = alltrue([
      for origin in var.origins : origin.port == null ? true : contains([80, 443], origin.port) || origin.port >= 1024 && origin.port <= 65535
    ])
    error_message = "origins[*].port must be 80, 443 or from 1024 to 65535."
  }

  # CloudFront would ignore them without a word.
  validation {
    condition = alltrue([
      for origin in var.origins : origin.s3 == null ? true : alltrue([
        for value in [origin.protocol, origin.port, origin.forward_host, origin.timeout_in_seconds, origin.keepalive_timeout_in_seconds] : value == null
      ])
    ])
    error_message = "origins[*] with s3 accepts no protocol, port, forward_host, timeout_in_seconds or keepalive_timeout_in_seconds."
  }

  # The certificate of a load balancer covers the domain of the visitor, and never the name that AWS gives to it.
  validation {
    condition = alltrue([
      for origin in var.origins : origin.load_balancer == null || origin.protocol == "http" ? true : origin.forward_host != false
    ])
    error_message = "origins[*].forward_host must not be false with a load_balancer over https, or CloudFront refuses its certificate."
  }

  validation {
    condition = alltrue([
      for origin in var.origins : origin.timeout_in_seconds == null ? true : origin.timeout_in_seconds >= 1 && origin.timeout_in_seconds <= 120
    ])
    error_message = "origins[*].timeout_in_seconds must be from 1 to 120."
  }

  validation {
    condition = alltrue([
      for origin in var.origins : origin.keepalive_timeout_in_seconds == null ? true : origin.keepalive_timeout_in_seconds >= 1 && origin.keepalive_timeout_in_seconds <= 300
    ])
    error_message = "origins[*].keepalive_timeout_in_seconds must be from 1 to 300."
  }

  validation {
    condition = alltrue([
      for origin in var.origins : origin.total_timeout_in_seconds == null ? true : origin.total_timeout_in_seconds >= coalesce(origin.timeout_in_seconds, 30)
    ])
    error_message = "origins[*].total_timeout_in_seconds must not be less than timeout_in_seconds, which is 30 by default."
  }

  validation {
    condition     = alltrue([for origin in var.origins : contains([1, 2, 3], origin.connection_attempts)])
    error_message = "origins[*].connection_attempts must be 1, 2 or 3."
  }

  validation {
    condition     = alltrue([for origin in var.origins : origin.connection_timeout_in_seconds >= 1 && origin.connection_timeout_in_seconds <= 10])
    error_message = "origins[*].connection_timeout_in_seconds must be from 1 to 10."
  }

  validation {
    condition = alltrue(flatten([
      for origin in var.origins : [
        for name in keys(origin.headers) : !can(regex(
          "^(cache-control|connection|content-length|cookie|host|if-(match|modified-since|none-match|range|unmodified-since)|max-forwards|pragma|proxy-.*|range|request-range|te|trailer|transfer-encoding|upgrade|via|x-amz-.*|x-edge-.*|x-real-ip)$",
          lower(name),
        ))
      ]
    ]))
    error_message = "origins[*].headers must not have a name that CloudFront keeps to itself, such as Host, Cookie, Cache-Control or one that starts with X-Amz-, X-Edge- or Proxy-."
  }

  validation {
    condition     = alltrue([for origin in var.origins : origin.shield_region == null ? true : can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]$", origin.shield_region))])
    error_message = "origins[*].shield_region must be a region, such as us-east-1."
  }
}

variable "default_behavior" {
  description = <<-EOT
    What to do with a request that no path of `behaviors` takes. With a bucket, the root of the distribution answers with its `index.html`.

    - `origin`: key of `origins`.
    - `cache`: `optimized`, the default of a bucket, caches by the address alone, without cookie, header or query string, with the managed policy CachingOptimized. The `Host` is not in that key either: an origin that answers differently by domain must not be `optimized` with several `aliases`, or what it answers on one domain is served on the others. The `cloudfront.net` address is always one domain more. `disabled`, the default of a server, caches nothing, and CloudFront compresses nothing without a cache. `origin` obeys the `Cache-Control` of the origin, with the `Host`, the cookies and the query string in the key, so it takes only an origin with `forward_host`. The `Authorization` header goes to the origin with it, but is not in the key: the answer to a request that has it must say `Cache-Control: private` or `no-store`, or the next visitor gets it.
    - `allowed_methods`: `GET` and `HEAD`, those and `OPTIONS`, or all seven. By default, `GET` and `HEAD` for a bucket and all seven for a server. Only the answers to `GET` and `HEAD` are cached.
    - `https_only`: `false`, the default, redirects HTTP to HTTPS. `true` refuses it with 403.
    - `compress`: whether CloudFront compresses the answers, `true` by default. A path with `cache = "disabled"` has none to compress.
    - `trusted_key_group_ids`: IDs of key groups of CloudFront. With any, the path answers only a request with a signed URL or signed cookies, made with a key of one of them: the key groups and the signing are yours. None by default. Such a path is not cached by default (see `cache`).
    - `cache_policy_id`: ID of a cache policy, in place of `cache`. The module does not read it: keep what varies by cookie out of the cache, or put the cookies in the key, or the answer of one visitor goes to another. The same goes for the `Host`, with several `aliases`.
    - `origin_request_policy_id`: ID of an origin request policy, in place of what the module sends to the origin. That is nothing to a bucket. A server with `disabled` or `origin` gets everything, with the `Host` only when `forward_host` is on. With `optimized` or `cache_policy_id`, a server gets only the `Host`, when `forward_host` is on, besides what is in the key of the cache policy. The policy must not send the `Host` to a bucket, nor the cookies with `cache = "optimized"`.
    - `response_headers_policy_id`: ID of a response headers policy, in place of the one of `response_headers` or, without it, of the managed SecurityHeadersPolicy.
    - `pages`: how the address of a page finds its file in the bucket of a site. `directory` takes `/about` to `/about/index.html`, as Astro, Docusaurus and Hugo publish it, `file` to `/about.html`, as a static export of Next.js does, and `spa` takes every page to one `index.html`, for a single-page application, such as one of Vite: on a path of `behaviors`, to the one of the folder of its path, as `/app/index.html` on `/app/*`, and on `default_behavior`, or with `strip_prefix`, to the `/index.html` at the root of the origin. A last part with an extension, such as `app.3f9a.js`, is a file and stays (the version `1.0.0` is not an extension), as does what is under `/.well-known/`. Only for an `s3` origin, and on a path of `behaviors` it needs a path that ends in `/*`, so that the address of a page stays in the path; `spa` takes no other wildcard there. An application needs `spa`, and not an error page: an error page answers for every origin, and the 404 of an API would become a 200.
    - `trailing_slash`: `add` or `remove` redirects each page to its address with or without the final `/`. Needs `pages`.
    - `viewer_request`: your own code for each request of the path, as `{ code, key_value_store = { arn } }`. `code` is a CloudFront Function of the runtime `cloudfront-js-2.0`, with its handler declared as `function handler(event)`, `async` or not, and, when it needs them, `import` lines. The module calls it from a `handler` of its own: the names that start with `tfbox` are taken. It runs after the redirects, and gets the request before `pages` and `strip_prefix` rewrite it; on a path with either of them, the slashes in a row of its `uri` are already one, as the origin gets it. An answer that it returns, such as a 401, ends the request. It may send the request to another origin with `cf.selectRequestOriginById` and the key of that origin in `origins`. `key_value_store` is the store that the code reads. A path with `viewer_request` is not cached by default (see `cache`).
    - `viewer_response`: the same, for each answer to the visitor. CloudFront does not run it when the origin answers with 400 or more ([restrictions](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/edge-function-restrictions-all.html)).

    CloudFront keeps each answer by the address that goes to the origin, after any rewrite, without the path that took the request or its origin: paths that ask for the same address share the copy. So a path with `viewer_request` or `trusted_key_group_ids` is `disabled` by default, on a bucket too, and a path with `strip_prefix` is never cached. With `cache` or `cache_policy_id` set on a path with code or signed links, another path that asks for the same address gets the stored answer without passing through either. Code that changes the address or picks the origin needs `cache = "disabled"`.

    To keep a part private, with `viewer_request` or `trusted_key_group_ids`, put it in a bucket or a server of its own, and guard the path of `behaviors` that leads there. A test of `request.uri` in your code, or one bucket split between paths, may not keep it apart, because the same file can be asked for by an address written another way: CloudFront may not match `/private%2Freport` with `/private/*`, and S3 can read it as `private/report`.

    An error in the code answers 503. What it writes with `console.log` goes to the log group `/aws/cloudfront/function/<name of the function>` in us-east-1, which AWS creates and the module does not control: set its retention outside the module.
  EOT
  type = object({
    origin                     = string
    cache                      = optional(string)
    allowed_methods            = optional(set(string))
    https_only                 = optional(bool, false)
    compress                   = optional(bool, true)
    trusted_key_group_ids      = optional(set(string), [])
    cache_policy_id            = optional(string)
    origin_request_policy_id   = optional(string)
    response_headers_policy_id = optional(string)
    pages                      = optional(string)
    trailing_slash             = optional(string)
    viewer_request             = optional(object({ code = string, key_value_store = optional(object({ arn = string })) }))
    viewer_response            = optional(object({ code = string, key_value_store = optional(object({ arn = string })) }))
  })
  nullable = false

  validation {
    condition     = contains(keys(var.origins), var.default_behavior.origin)
    error_message = "default_behavior.origin must be a key of origins."
  }

  validation {
    condition     = var.default_behavior.cache == null ? true : contains(["optimized", "disabled", "origin"], var.default_behavior.cache)
    error_message = "default_behavior.cache must be \"optimized\", \"disabled\" or \"origin\"."
  }

  validation {
    condition     = var.default_behavior.cache == null || var.default_behavior.cache_policy_id == null
    error_message = "default_behavior must not have both cache and cache_policy_id."
  }

  # The policy that obeys the origin sends it the Host of the visitor, and makes the Host part of the key.
  validation {
    condition = var.default_behavior.cache != "origin" ? true : alltrue([
      for key, origin in var.origins : coalesce(origin.forward_host, origin.load_balancer != null) if key == var.default_behavior.origin
    ])
    error_message = "default_behavior.cache must be \"origin\" only with an origin that receives the Host of the visitor (forward_host)."
  }

  validation {
    condition = var.default_behavior.allowed_methods == null ? true : contains(
      ["GET,HEAD", "GET,HEAD,OPTIONS", "DELETE,GET,HEAD,OPTIONS,PATCH,POST,PUT"],
      join(",", sort(var.default_behavior.allowed_methods)),
    )
    error_message = "default_behavior.allowed_methods must be GET and HEAD, those and OPTIONS, or all seven methods."
  }

  validation {
    condition = alltrue([
      for id in [var.default_behavior.cache_policy_id, var.default_behavior.origin_request_policy_id, var.default_behavior.response_headers_policy_id] :
      id == null ? true : can(regex("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", id))
    ])
    error_message = "default_behavior.cache_policy_id, origin_request_policy_id and response_headers_policy_id must be the ID of a policy, and not its name or ARN."
  }

  # The managed policies that forward the Host of the visitor. S3 would take it for the name of a bucket.
  validation {
    condition = !contains(local.host_forwarding_policies, coalesce(var.default_behavior.origin_request_policy_id, "none")) ? true : alltrue([
      for key, origin in var.origins : origin.s3 == null if key == var.default_behavior.origin
    ])
    error_message = "default_behavior.origin_request_policy_id must not forward the Host of the visitor to an s3 origin, which would refuse every request."
  }

  # That cache ignores the cookies and the query string. An origin that reads them would have its answer to one visitor served to all.
  validation {
    condition     = !(var.default_behavior.cache == "optimized" && contains(local.cookie_forwarding_policies, coalesce(var.default_behavior.origin_request_policy_id, "none")))
    error_message = "default_behavior.origin_request_policy_id must not forward the cookies of the visitor with cache = \"optimized\", which would serve the answer of one visitor to another."
  }

  validation {
    condition     = var.default_behavior.pages == null ? true : contains(["directory", "file", "spa"], var.default_behavior.pages)
    error_message = "default_behavior.pages must be \"directory\", \"file\" or \"spa\"."
  }

  validation {
    condition = var.default_behavior.pages == null ? true : alltrue([
      for key, origin in var.origins : origin.s3 != null if key == var.default_behavior.origin
    ])
    error_message = "default_behavior.pages is only for an s3 origin."
  }

  validation {
    condition     = var.default_behavior.trailing_slash == null ? true : contains(["add", "remove"], var.default_behavior.trailing_slash)
    error_message = "default_behavior.trailing_slash must be \"add\" or \"remove\"."
  }

  validation {
    condition     = var.default_behavior.trailing_slash == null ? true : var.default_behavior.pages != null
    error_message = "default_behavior.trailing_slash needs pages."
  }

  validation {
    condition = alltrue([
      for function in [var.default_behavior.viewer_request, var.default_behavior.viewer_response] :
      function == null ? true : can(regex(local.handler_declaration, function.code))
    ])
    error_message = "default_behavior.viewer_request.code and viewer_response.code must declare the handler as \"function handler(event)\" or \"async function handler(event)\", and not as a const or a variable."
  }
}

variable "behaviors" {
  description = <<-EOT
    What to do with each path, in the order in which CloudFront tries them: the first that matches wins, so the more specific path comes first. A path that an earlier one covers is refused.

    - `path`: path pattern, such as `/api/*` or `*.png`, where `*` is any number of characters and `?` exactly one. It starts with `/` or `*` and is case-sensitive, and `/api/*` does not take `/api`, which needs an item of its own. `*` and `/*`, which are `default_behavior`, are refused.
    - `origin`: key of `origins`.
    - `cache`, `allowed_methods`, `https_only`, `compress`, `trusted_key_group_ids`, `cache_policy_id`, `origin_request_policy_id`, `response_headers_policy_id`, `pages`, `trailing_slash`, `viewer_request` and `viewer_response`: as in `default_behavior`. A bucket needs `pages` on a path that takes `/` or that strips its prefix, or it would list its objects to anyone. `pages` needs a path that ends in `/*`, so the path `/` alone is for `default_behavior`, not for a bucket of `behaviors`. With `trailing_slash = "remove"` on `/docs/*`, `/docs/` goes to `/docs`, which that pattern does not take: the plan refuses it when the path that takes `/docs`, or `default_behavior`, adds the slash, because the two would redirect to each other.
    - `strip_prefix`: `true` sends the origin the path without the prefix of `path`: with `/api/*`, `/api/orders` arrives as `/orders` and `/api/` as `/`. `path` must end in `/*` and have no other wildcard. Such a path is not cached: `cache`, if set, must be `disabled`, and `cache_policy_id` the managed CachingDisabled. Off by default.
  EOT
  type = list(object({
    path                       = string
    origin                     = string
    cache                      = optional(string)
    allowed_methods            = optional(set(string))
    https_only                 = optional(bool, false)
    compress                   = optional(bool, true)
    trusted_key_group_ids      = optional(set(string), [])
    cache_policy_id            = optional(string)
    origin_request_policy_id   = optional(string)
    response_headers_policy_id = optional(string)
    pages                      = optional(string)
    trailing_slash             = optional(string)
    strip_prefix               = optional(bool, false)
    viewer_request             = optional(object({ code = string, key_value_store = optional(object({ arn = string })) }))
    viewer_response            = optional(object({ code = string, key_value_store = optional(object({ arn = string })) }))
  }))
  default  = []
  nullable = false

  validation {
    condition     = alltrue([for behavior in var.behaviors : can(regex("^[/*][0-9A-Za-z_.*$/~\"'@:+&?-]{0,254}$", behavior.path))])
    error_message = "behaviors[*].path must have from 1 to 255 characters, among letters, digits and _ - . * ? $ / ~ \" ' @ : + &, and start with \"/\" or \"*\"."
  }

  validation {
    condition     = alltrue([for behavior in var.behaviors : !can(regex("^/?[*]+$", behavior.path))])
    error_message = "behaviors[*].path must not be \"*\" or \"/*\", which take every request: that is default_behavior."
  }

  validation {
    condition     = length(distinct(var.behaviors[*].path)) == length(var.behaviors)
    error_message = "behaviors[*].path must not repeat."
  }

  # What an earlier path covers never takes a request. A "?" does not cover a "*".
  validation {
    condition = alltrue(flatten([
      for i, later in var.behaviors : [
        for j, earlier in var.behaviors : !can(regex(
          "^${replace(replace(replace(earlier.path, "/([.+$])/", "\\$1"), "*", ".*"), "?", "[^*]")}$", later.path
        )) if j < i && earlier.path != later.path
      ]
    ]))
    error_message = "behaviors[*].path must not be covered by the path of an earlier item, which would take all of its requests. Put the more specific path first."
  }

  validation {
    condition     = alltrue([for behavior in var.behaviors : contains(keys(var.origins), behavior.origin)])
    error_message = "behaviors[*].origin must be a key of origins."
  }

  validation {
    condition     = alltrue([for behavior in var.behaviors : behavior.strip_prefix ? can(regex("^(/[^/*?]+)+/[*]$", behavior.path)) : true])
    error_message = "behaviors[*].strip_prefix needs a path without wildcards but the \"/*\" at the end, such as \"/api/*\"."
  }

  # CloudFront would keep the answer by the address without the prefix, which another path also asks for.
  validation {
    condition = alltrue([
      for behavior in var.behaviors : behavior.strip_prefix ? (
        coalesce(behavior.cache, "disabled") == "disabled" && coalesce(behavior.cache_policy_id, local.cache_policies.disabled) == local.cache_policies.disabled
      ) : true
    ])
    error_message = "behaviors[*] with strip_prefix must not be cached: leave cache out or set it to \"disabled\", and give cache_policy_id only the ID of CachingDisabled. CloudFront keeps each answer by the address without the prefix, and would give it to whoever asks another path for that address."
  }

  # The root of a bucket answers with the list of its objects, unless pages takes it to a file. A path takes "/" when
  # what is left of it without "*" is "/" or "?".
  validation {
    condition = alltrue([
      for behavior in var.behaviors :
      behavior.strip_prefix || contains(["/", "?"], replace(behavior.path, "*", "")) ? behavior.pages != null || try(var.origins[behavior.origin].s3 == null, true) : true
    ])
    error_message = "behaviors[*] with an s3 origin needs pages when it strips the prefix or takes the path \"/\", or the bucket would list its objects to anyone. pages needs a path that ends in \"/*\": leave the path \"/\" to default_behavior."
  }

  validation {
    condition     = alltrue([for behavior in var.behaviors : behavior.cache == null ? true : contains(["optimized", "disabled", "origin"], behavior.cache)])
    error_message = "behaviors[*].cache must be \"optimized\", \"disabled\" or \"origin\"."
  }

  validation {
    condition     = alltrue([for behavior in var.behaviors : behavior.cache == null || behavior.cache_policy_id == null])
    error_message = "behaviors[*] must not have both cache and cache_policy_id."
  }

  validation {
    condition = alltrue([
      for behavior in var.behaviors : behavior.cache != "origin" ? true : try(
        coalesce(var.origins[behavior.origin].forward_host, var.origins[behavior.origin].load_balancer != null),
        true,
      )
    ])
    error_message = "behaviors[*].cache must be \"origin\" only with an origin that receives the Host of the visitor (forward_host)."
  }

  validation {
    condition = alltrue([
      for behavior in var.behaviors : behavior.allowed_methods == null ? true : contains(
        ["GET,HEAD", "GET,HEAD,OPTIONS", "DELETE,GET,HEAD,OPTIONS,PATCH,POST,PUT"],
        join(",", sort(behavior.allowed_methods)),
      )
    ])
    error_message = "behaviors[*].allowed_methods must be GET and HEAD, those and OPTIONS, or all seven methods."
  }

  validation {
    condition = alltrue(flatten([
      for behavior in var.behaviors : [
        for id in [behavior.cache_policy_id, behavior.origin_request_policy_id, behavior.response_headers_policy_id] :
        id == null ? true : can(regex("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", id))
      ]
    ]))
    error_message = "behaviors[*].cache_policy_id, origin_request_policy_id and response_headers_policy_id must be the ID of a policy, and not its name or ARN."
  }

  validation {
    condition = alltrue([
      for behavior in var.behaviors :
      !contains(local.host_forwarding_policies, coalesce(behavior.origin_request_policy_id, "none")) ? true : try(
        var.origins[behavior.origin].s3 == null, true
      )
    ])
    error_message = "behaviors[*].origin_request_policy_id must not forward the Host of the visitor to an s3 origin, which would refuse every request."
  }

  validation {
    condition = alltrue([
      for behavior in var.behaviors : !(behavior.cache == "optimized" && contains(local.cookie_forwarding_policies, coalesce(behavior.origin_request_policy_id, "none")))
    ])
    error_message = "behaviors[*].origin_request_policy_id must not forward the cookies of the visitor with cache = \"optimized\", which would serve the answer of one visitor to another."
  }

  validation {
    condition     = alltrue([for behavior in var.behaviors : behavior.pages == null ? true : contains(["directory", "file", "spa"], behavior.pages)])
    error_message = "behaviors[*].pages must be \"directory\", \"file\" or \"spa\"."
  }

  validation {
    condition     = alltrue([for behavior in var.behaviors : behavior.pages == null ? true : try(var.origins[behavior.origin].s3 != null, true)])
    error_message = "behaviors[*].pages is only for an s3 origin."
  }

  # pages adds "index.html" or ".html" to the address. Under a path that ends in "/*", it stays in the path, and not
  # in the address that another path caches.
  validation {
    condition     = alltrue([for behavior in var.behaviors : behavior.pages == null ? true : can(regex("/[*]$", behavior.path))])
    error_message = "behaviors[*].pages needs a path that ends in \"/*\", such as \"/docs/*\", so that the address of a page stays in the path."
  }

  validation {
    condition     = alltrue([for behavior in var.behaviors : behavior.pages != "spa" ? true : can(regex("^[^*?]*/[*]$", behavior.path))])
    error_message = "behaviors[*].pages = \"spa\" needs a path without other wildcards than the \"/*\" at the end, such as \"/app/*\": every page of the application is the index.html of that folder."
  }

  validation {
    condition     = alltrue([for behavior in var.behaviors : behavior.trailing_slash == null ? true : contains(["add", "remove"], behavior.trailing_slash)])
    error_message = "behaviors[*].trailing_slash must be \"add\" or \"remove\"."
  }

  validation {
    condition     = alltrue([for behavior in var.behaviors : behavior.trailing_slash == null ? true : behavior.pages != null])
    error_message = "behaviors[*].trailing_slash needs pages."
  }

  validation {
    condition = alltrue(flatten([
      for behavior in var.behaviors : [
        for function in [behavior.viewer_request, behavior.viewer_response] :
        function == null ? true : can(regex(local.handler_declaration, function.code))
      ]
    ]))
    error_message = "behaviors[*].viewer_request.code and viewer_response.code must declare the handler as \"function handler(event)\" or \"async function handler(event)\", and not as a const or a variable."
  }
}

variable "aliases" {
  description = "Domain names that open the distribution, such as `example.com` or `*.example.com`, in lowercase and without scheme, path or final dot. `certificate` has to cover each one, and `zone_ids` writes their DNS records. The domains that only redirect go in `redirects.hosts`, and are added to these. A load balancer over HTTPS needs at least one, because its certificate has to cover the domain that the visitor opens. The plan does not see it, but the apply fails for a name that another distribution already has. Empty, the default, leaves only the `cloudfront.net` address, the output `dns_name`."
  type        = set(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for name in var.aliases : can(regex("^(\\*\\.)?([0-9a-z_]([0-9a-z_-]*[0-9a-z_])?\\.)+[a-z][0-9a-z-]*$", name))])
    error_message = "aliases must have only domain names in lowercase, such as \"example.com\" or \"*.example.com\", without scheme, path or final dot."
  }

  # CloudFront sends the Host that the visitor asked for to the load balancer, and no certificate covers cloudfront.net.
  validation {
    condition     = length(var.aliases) > 0 || alltrue([for origin in var.origins : origin.load_balancer == null || origin.protocol == "http"])
    error_message = "aliases must not be empty when a load_balancer uses https: its certificate has to cover the domain that the visitor opens."
  }
}

variable "certificate" {
  description = <<-EOT
    Certificate of the names of `aliases` and `redirects.hosts`, of AWS Certificate Manager in us-east-1, the only region that CloudFront reads. With the module `acm-certificate`, set `region = "us-east-1"` there, and pass its output `arn` here. It has to cover every name: the plan does not read it, and AWS refuses at the apply one that does not. Null, the default, leaves only the `cloudfront.net` address. Set it with a domain in `aliases` or `redirects.hosts`, never for that address alone. A load balancer over HTTPS needs another certificate, in its own region.

    - `arn`: ARN of the certificate.
    - `minimum_tls_version`: security policy of CloudFront, which sets the oldest TLS that a visitor may use: `TLSv1.2_2025`, the default, `TLSv1.2_2021` or `TLSv1.3_2025`.
  EOT
  type = object({
    arn                 = string
    minimum_tls_version = optional(string, "TLSv1.2_2025")
  })
  default = null

  validation {
    condition     = var.certificate == null ? true : can(regex("^arn:aws[a-z-]*:acm:us-east-1:[0-9]{12}:certificate/.+$", var.certificate.arn))
    error_message = "certificate.arn must be the ARN of an ACM certificate in us-east-1, the only region that CloudFront reads."
  }

  validation {
    condition     = var.certificate == null ? true : contains(["TLSv1.2_2021", "TLSv1.2_2025", "TLSv1.3_2025"], var.certificate.minimum_tls_version)
    error_message = "certificate.minimum_tls_version must be \"TLSv1.2_2021\", \"TLSv1.2_2025\" or \"TLSv1.3_2025\"."
  }

  validation {
    condition     = var.certificate != null || length(var.aliases) + length(var.redirects.hosts) == 0
    error_message = "certificate must be set when there are aliases or redirects.hosts."
  }
}

variable "zone_ids" {
  description = "ID of the public Route 53 zone of each domain, by the name of the domain, such as `{ \"example.com\" = module.zone.zone_id }`, with the output of the module `route53-zone`: the same map that the module `acm-certificate` takes. The module writes there an alias record to the distribution, A and, with `ipv6`, AAAA, for every name of `aliases` and `redirects.hosts`, in the zone with the longest name that holds it, so every name needs a zone. Empty, the default, writes no record: point each name to the output `dns_name`."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for name in keys(var.zone_ids) : can(regex("^([0-9a-z_]([0-9a-z_-]*[0-9a-z_])?\\.)+[a-z][0-9a-z-]*$", name))])
    error_message = "zone_ids must have only domain names in lowercase as keys, without a wildcard or a final dot."
  }

  # A name outside every zone would be left without a record, without a word.
  validation {
    condition = length(var.zone_ids) == 0 || alltrue([
      for host in setunion(var.aliases, keys(var.redirects.hosts)) : anytrue([for zone in keys(var.zone_ids) : host == zone || endswith(host, ".${zone}")])
    ])
    error_message = "zone_ids must have the zone of every name of aliases and redirects.hosts: its key is the domain of the zone, and the name is that domain or ends with it. Use {} to write the records outside the module."
  }
}

variable "redirects" {
  description = <<-EOT
    Addresses that only send the visitor to another, answered by a function at the edge before anything else: 301 to a `GET` or `HEAD`, 308, which keeps the body, to the other methods. The browser keeps the answer for an hour, and several reasons to redirect, such as `www`, an old path and the final `/`, make a single one.

    - `hosts`: domains that only send the visitor to another, as `{ "www.example.com" = "example.com" }`, with the same path and query string. Each key becomes a name of the distribution, which `certificate` has to cover and `zone_ids`, when it has any zone, has to hold. Keys and values are domain names in lowercase, without scheme, path or wildcard, and a value must not be a domain that redirects too. A flat-rate pricing plan of CloudFront covers a single root domain, so it takes no domain of another root.
    - `paths`: where each old path goes, as `{ "/old" = "/new" }`. The key is a path as the browser sends it, percent-encoded, without wildcard or query string. The value is a path of the distribution, which gets the query string of the request, or an `https://` address, which does not. It is sent as written: write a path the way `trailing_slash` would, or the visitor is redirected twice.
  EOT
  type = object({
    hosts = optional(map(string), {})
    paths = optional(map(string), {})
  })
  default  = {}
  nullable = false

  validation {
    condition = alltrue(flatten([
      for from, to in var.redirects.hosts : [for name in [from, to] : can(regex("^([0-9a-z_]([0-9a-z_-]*[0-9a-z_])?\\.)+[a-z][0-9a-z-]*$", name))]
    ]))
    error_message = "redirects.hosts must go from a domain name to a domain name, both in lowercase, without scheme, path, wildcard or final dot."
  }

  # The visitor would be redirected twice.
  validation {
    condition     = alltrue([for to in values(var.redirects.hosts) : !contains(keys(var.redirects.hosts), to)])
    error_message = "redirects.hosts must not lead to a domain that redirects too."
  }

  # A browser percent-encodes spaces and accents, so a key written with them would never match.
  validation {
    condition     = alltrue([for from, to in var.redirects.paths : can(regex("^/[!-~]*$", from)) && !can(regex("[?#*]", from)) && can(regex("^(/|https://)[^\\s]*$", to))])
    error_message = "redirects.paths must go from a percent-encoded path, without wildcard or query string, to a path or to an https:// address."
  }

  validation {
    condition = alltrue([
      for from, to in var.redirects.paths : !contains(
        [for other in keys(var.redirects.paths) : other == "/" ? other : trimsuffix(other, "/")],
        [for path in [split("?", split("#", to)[0])[0]] : path == "/" ? path : trimsuffix(path, "/")][0],
      )
    ])
    error_message = "redirects.paths must not lead to a path that redirects too, with or without the final slash. For the final slash alone, use trailing_slash."
  }
}

variable "errors" {
  description = <<-EOT
    What to answer in the place of an error, by its status code: 400, 403, 404, 405, 414, 416, 500, 501, 502, 503 or 504. It applies to every origin and path: an error page of the site also takes the place of the same error of an API. An error page is read from the distribution, so CloudFront gets it from the origin of the path of `behaviors` that takes it, or else of `default_behavior`.

    - `page`: path of the error page, such as `/errors/404.html`. A maintenance page needs a bucket, outside the application that went down. None by default, so the answer of the origin goes on.
    - `status`: status code of the answer with `page`, the code of the error by default. `200` only when every origin is a bucket, or the error of a server would become a success.
    - `cache_ttl_in_seconds`: how long CloudFront keeps the error before asking the origin again, 10 by default, up to 31536000. On a path with `cache = "disabled"`, the default of a server, CloudFront keeps no error.
  EOT
  type = map(object({
    page                 = optional(string)
    status               = optional(number)
    cache_ttl_in_seconds = optional(number, 10)
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for code in keys(var.errors) : contains(["400", "403", "404", "405", "414", "416", "500", "501", "502", "503", "504"], code)])
    error_message = "errors must have only keys that are status codes CloudFront replaces: 400, 403, 404, 405, 414, 416, 500, 501, 502, 503 or 504."
  }

  validation {
    condition     = alltrue([for error in var.errors : error.page == null ? true : startswith(error.page, "/")])
    error_message = "errors[*].page must start with a slash."
  }

  validation {
    condition     = alltrue([for error in var.errors : error.status == null ? true : error.page != null])
    error_message = "errors[*].status needs page."
  }

  validation {
    condition     = alltrue([for error in var.errors : error.status == null ? true : contains([200, 400, 403, 404, 405, 414, 416, 500, 501, 502, 503, 504], error.status)])
    error_message = "errors[*].status must be 200, 400, 403, 404, 405, 414, 416, 500, 501, 502, 503 or 504."
  }

  # The pages are of the whole distribution: an API that answers 404 would start to answer 200, with a page.
  validation {
    condition     = alltrue([for error in var.errors : error.status != 200]) || alltrue([for origin in var.origins : origin.s3 != null])
    error_message = "errors[*].status must not be 200 when an origin is not s3, because the errors of an API would become a success. For a single-page application, use pages = \"spa\"."
  }

  validation {
    condition     = alltrue([for error in var.errors : error.cache_ttl_in_seconds >= 0 && error.cache_ttl_in_seconds <= 31536000])
    error_message = "errors[*].cache_ttl_in_seconds must be from 0 to 31536000."
  }
}

variable "response_headers" {
  description = <<-EOT
    Security headers of the answers. Null, the default, gives the managed SecurityHeadersPolicy of AWS to every path without `response_headers_policy_id`: its `X-Frame-Options: SAMEORIGIN` keeps another site from showing this one in an iframe, unless the origin sends a `Content-Security-Policy` with `frame-ancestors`. Set, even to `{}`, the module creates a response headers policy of its own, `<name>-headers`, for those paths, one of the 20 that an account takes by default. Each security header is added only when the origin does not send its own, except `X-Content-Type-Options: nosniff`, which always goes. `X-XSS-Protection`, which the managed policy sends and browsers no longer use, is left out.

    - `content_security_policy`: the `Content-Security-Policy`, of up to 1,783 characters, a quota that AWS can raise. None by default.
    - `frame_options`: the `X-Frame-Options`. `SAMEORIGIN`, the default, lets only pages of the same domain show a page in an iframe, and `DENY` none, so either keeps another site out. To let one in, name it in `frame-ancestors`, in `content_security_policy`, which browsers obey in the place of `frame_options`.
    - `referrer_policy`: the `Referrer-Policy`, `strict-origin-when-cross-origin` by default, or `no-referrer`, `no-referrer-when-downgrade`, `origin`, `origin-when-cross-origin`, `same-origin`, `strict-origin` or `unsafe-url`.
    - `hsts`: the `Strict-Transport-Security`, as `{ max_age_in_seconds, include_subdomains, preload }`: by default, 31536000 seconds, without the subdomains and without the preload list. `preload` needs `include_subdomains` and at least 31536000 seconds.
    - `custom`: more headers, by name, which take the place of the ones of the origin with the same name: up to 10, a quota that AWS can raise. A security header is refused.
    - `remove`: headers that the distribution takes out of the answers, such as `Server`.
  EOT
  type = object({
    content_security_policy = optional(string)
    frame_options           = optional(string, "SAMEORIGIN")
    referrer_policy         = optional(string, "strict-origin-when-cross-origin")
    hsts = optional(object({
      max_age_in_seconds = optional(number, 31536000)
      include_subdomains = optional(bool, false)
      preload            = optional(bool, false)
    }), {})
    custom = optional(map(string), {})
    remove = optional(set(string), [])
  })
  default = null

  validation {
    condition     = var.response_headers == null ? true : contains(["DENY", "SAMEORIGIN"], var.response_headers.frame_options)
    error_message = "response_headers.frame_options must be \"DENY\" or \"SAMEORIGIN\". To let another site frame yours, name it in frame-ancestors, in content_security_policy."
  }

  validation {
    condition = var.response_headers == null ? true : contains([
      "no-referrer", "no-referrer-when-downgrade", "origin", "origin-when-cross-origin", "same-origin",
      "strict-origin", "strict-origin-when-cross-origin", "unsafe-url",
    ], var.response_headers.referrer_policy)
    error_message = "response_headers.referrer_policy must be \"no-referrer\", \"no-referrer-when-downgrade\", \"origin\", \"origin-when-cross-origin\", \"same-origin\", \"strict-origin\", \"strict-origin-when-cross-origin\" or \"unsafe-url\"."
  }

  validation {
    condition     = var.response_headers == null ? true : var.response_headers.hsts.max_age_in_seconds >= 0 && var.response_headers.hsts.max_age_in_seconds <= 63072000
    error_message = "response_headers.hsts.max_age_in_seconds must be from 0 to 63072000."
  }

  validation {
    condition     = var.response_headers == null ? true : !var.response_headers.hsts.preload || var.response_headers.hsts.include_subdomains && var.response_headers.hsts.max_age_in_seconds >= 31536000
    error_message = "response_headers.hsts.preload needs include_subdomains and max_age_in_seconds of at least 31536000."
  }

  validation {
    condition = var.response_headers == null ? true : alltrue([
      for name in keys(var.response_headers.custom) : !contains([
        "content-security-policy", "referrer-policy", "strict-transport-security", "x-content-type-options", "x-frame-options", "x-xss-protection",
      ], lower(name))
    ])
    error_message = "response_headers.custom must not have a security header: set content_security_policy, frame_options, referrer_policy or hsts. X-Content-Type-Options always goes, and X-XSS-Protection is left out."
  }
}

variable "access_logs" {
  description = <<-EOT
    Access log of the distribution, as JSON in the CloudWatch log group `/aws/cloudfront/<name>` of us-east-1, the only region through which CloudFront delivers it. On by default. A distribution takes one delivery source, so creating another for this one, in the console or elsewhere, fails. A change to the log takes up to 12 hours to take effect.

    - `enabled`: `true` by default.
    - `retention_in_days`: how long CloudWatch keeps the logs, 30 by default: 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288 or 3653, or 0 to keep them forever.
    - `kms_key_arn`: KMS key of us-east-1 that encrypts the log group. Its key policy has to let CloudWatch Logs use it.
    - `fields`: fields of each record, in place of the 18 of the module: `timestamp(ms)`, `c-ip`, `c-country`, `cs-method`, `x-host-header`, `cs-uri-stem`, `cache-behavior-path-pattern`, `sc-status`, `sc-bytes`, `cs-bytes`, `time-taken`, `x-edge-location`, `x-edge-result-type`, `x-edge-detailed-result-type`, `x-edge-request-id`, `cs-protocol`, `ssl-protocol` and `cs(User-Agent)`. The 18 have the IP of the visitor, and leave out the query string and the cookies, which carry tokens. `cs(Referer)` is not one of them either, as it carries the query string of the page before: to have it, give `fields` the 18 and `cs(Referer)`.
  EOT
  type = object({
    enabled           = optional(bool, true)
    retention_in_days = optional(number, 30)
    kms_key_arn       = optional(string)
    fields            = optional(list(string))
  })
  default  = {}
  nullable = false

  validation {
    condition = contains(
      [0, 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653],
      var.access_logs.retention_in_days,
    )
    error_message = "access_logs.retention_in_days must be 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288 or 3653, or 0 to keep the logs forever."
  }

  validation {
    condition     = var.access_logs.kms_key_arn == null ? true : can(regex("^arn:aws[a-z-]*:kms:us-east-1:[0-9]{12}:key/.+$", var.access_logs.kms_key_arn))
    error_message = "access_logs.kms_key_arn must be the ARN of a KMS key in us-east-1, where the log is."
  }

  validation {
    condition     = var.access_logs.fields == null ? true : length(var.access_logs.fields) > 0
    error_message = "access_logs.fields must have at least one field."
  }
}

variable "web_acl" {
  description = "Web ACL of AWS WAF that filters the requests, as `{ arn }`, with the CLOUDFRONT scope, which is always in us-east-1. Null, the default, attaches none, and the apply detaches one that was attached outside of the module. A distribution on a flat-rate pricing plan must have one."
  type        = object({ arn = string })
  default     = null

  validation {
    condition     = var.web_acl == null ? true : can(regex("^arn:aws[a-z-]*:wafv2:us-east-1:[0-9]{12}:global/webacl/.+$", var.web_acl.arn))
    error_message = "web_acl.arn must be the ARN of a web ACL with the CLOUDFRONT scope, which is always in us-east-1."
  }
}

variable "geo_restriction" {
  description = <<-EOT
    Countries that may open the distribution, or that may not, by their ISO 3166-1 codes of two capital letters, such as `BR`. Takes one of the two lists, not both, and a visitor kept out gets a 403. Null, the default, restricts no country.

    - `allow`: only these countries.
    - `deny`: every country but these.
  EOT
  type = object({
    allow = optional(set(string), [])
    deny  = optional(set(string), [])
  })
  default = null

  validation {
    condition     = var.geo_restriction == null ? true : (length(var.geo_restriction.allow) > 0) != (length(var.geo_restriction.deny) > 0)
    error_message = "geo_restriction must have either allow or deny."
  }

  validation {
    condition     = var.geo_restriction == null ? true : alltrue([for country in setunion(var.geo_restriction.allow, var.geo_restriction.deny) : can(regex("^[A-Z]{2}$", country))])
    error_message = "geo_restriction must have only ISO 3166-1 codes of two capital letters, such as \"BR\"."
  }
}

variable "price_class" {
  description = "Which edge locations answer: `PriceClass_All`, `PriceClass_200` or `PriceClass_100`. Only `PriceClass_All` has the ones of South America."
  type        = string
  default     = "PriceClass_All"
  nullable    = false

  validation {
    condition     = contains(["PriceClass_All", "PriceClass_200", "PriceClass_100"], var.price_class)
    error_message = "price_class must be \"PriceClass_All\", \"PriceClass_200\" or \"PriceClass_100\"."
  }
}

variable "http_version" {
  description = "Newest HTTP version for the visitor: `http1.1`, `http2`, `http3` or `http2and3`."
  type        = string
  default     = "http2and3"
  nullable    = false

  validation {
    condition     = contains(["http1.1", "http2", "http3", "http2and3"], var.http_version)
    error_message = "http_version must be \"http1.1\", \"http2\", \"http3\" or \"http2and3\"."
  }
}

variable "ipv6" {
  description = "Whether the distribution answers on IPv6 too."
  type        = bool
  default     = true
  nullable    = false
}

variable "cache_tag_header" {
  description = "Header of the answers of an origin with the tags of each object, separated by commas, such as `Cache-Tag`, or `x-amz-meta-cache-tag` for the metadata `cache-tag` of an object of a bucket. An invalidation of the path `#<tag>` then takes every object with that tag out of the cache. Null, the default, reads no tag."
  type        = string
  default     = null

  validation {
    condition     = var.cache_tag_header == null ? true : can(regex("^[0-9A-Za-z-]+$", var.cache_tag_header))
    error_message = "cache_tag_header must be the name of a header, with letters, digits and hyphens."
  }
}

variable "detailed_metrics" {
  description = "Whether CloudWatch gets the additional metrics of the distribution, such as the cache hit rate, the latency of the origins and the error rate by status code, which AWS charges apart. `false` by default."
  type        = bool
  default     = false
  nullable    = false
}

variable "wait_for_deployment" {
  description = "Whether the apply ends only when every edge location has the change, which takes a few minutes. With false, an apply that removes a load balancer origin, or changes its load balancer, port or protocol, may fail to delete the old VPC origin while the change still spreads: another apply deletes it."
  type        = bool
  default     = true
  nullable    = false
}

variable "tags" {
  description = "Tags of every resource that accepts them: the distribution, the VPC origins, the functions and the resources of the access log. CloudFront only gives a distribution an ID, so a `Name` tag is what tells it apart in the console. An `apply` that changes only the tags of a function may fail once with 412, a [defect of the provider](https://github.com/hashicorp/terraform-provider-aws/issues/49572): the tags are written all the same, and the next `apply` passes."
  type        = map(string)
  default     = {}
  nullable    = false
}
