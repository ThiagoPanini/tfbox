variable "name" {
  description = "Name of the API, with up to 64 letters, digits, hyphens and underscores. Every name the module derives starts with it. Changing it renames the API in place, but recreates the log group, which deletes its logs, and the permissions of the functions, which may refuse the API for a moment."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z_-]{1,64}$", var.name))
    error_message = "name must have from 1 to 64 characters, only letters, digits, hyphens and underscores."
  }
}

variable "description" {
  description = "Description of the API, of up to 1024 characters."
  type        = string
  default     = ""
  nullable    = false
}

variable "integrations" {
  description = <<-EOT
    Destinations of the routes, by name, with letters, digits, hyphens and underscores. Routes that name the same one share its destination and its timeout. Renaming one deletes its permission and creates another, so its function may refuse the API for a moment.

    - `lambda`: function that the routes invoke. The whole `lambda-function` module fits in it, as in `lambda = module.orders`: what is not listed below is ignored. `name` and the key of the integration have at most 76 characters together.
      - `arn`: ARN of the function, of one of its versions or of one of its aliases.
      - `permission`: whether the module lets the API invoke the function. Set to false for a function of another account, whose owner writes the permission, with `<execution_arn>/*/*` as `source_arn`. Defaults to true.
      - `payload_format_version`: format of the event that the function receives, `2.0` or `1.0`. Defaults to `2.0`.
      - `timeout`: timeout of the function, in seconds. With it, `plan` warns when the function may run longer than the API waits for its answer.
    - `timeout_in_seconds`: how long the API waits for the answer, from 0.05 to 30 seconds, with at most 3 decimal places. Defaults to 30.
  EOT
  type = map(object({
    lambda = optional(object({
      arn                    = string
      permission             = optional(bool, true)
      payload_format_version = optional(string, "2.0")
      timeout                = optional(number)
    }))
    timeout_in_seconds = optional(number, 30)
  }))
  nullable = false

  validation {
    condition     = alltrue([for key in keys(var.integrations) : can(regex("^[0-9A-Za-z_-]+$", key))])
    error_message = "integrations must have only keys with letters, digits, hyphens and underscores."
  }

  validation {
    condition     = alltrue([for integration in var.integrations : integration.lambda != null])
    error_message = "integrations[*] must have a destination: lambda."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.lambda == null ? true : can(regex("^arn:aws[a-z-]*:lambda:[a-z0-9-]+:[0-9]{12}:function:[0-9A-Za-z_-]+(:(\\$LATEST|[0-9A-Za-z_-]+))?$", integration.lambda.arn))
    ])
    error_message = "integrations[*].lambda.arn must be the ARN of a function, of one of its versions or of one of its aliases, such as \"arn:aws:lambda:us-east-1:123456789012:function:orders\"."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations :
      integration.timeout_in_seconds >= 0.05 && integration.timeout_in_seconds <= 30 && tonumber(format("%.3f", integration.timeout_in_seconds)) == integration.timeout_in_seconds
    ])
    error_message = "integrations[*].timeout_in_seconds must be from 0.05 to 30, with at most 3 decimal places."
  }

  # The statement_id of the permission takes 100 characters, and the module adds 24 of its own.
  validation {
    condition = alltrue([
      for key, integration in var.integrations : integration.lambda == null ? true : length("${var.name}${key}") <= 76
    ])
    error_message = "integrations keys of a function must have at most 76 characters minus the ones of name, so that the statement_id of its permission fits in 100."
  }
}

variable "routes" {
  description = <<-EOT
    Routes of the API, by `METHOD /path`, such as `GET /orders/{id}`, or `$default`, which takes every request that no other route takes. The methods are ANY, DELETE, GET, HEAD, OPTIONS, PATCH, POST and PUT. A path may have parameters, such as `{id}`, and end with a greedy one, such as `{proxy+}`. The module creates an integration of AWS for each route, and an API takes at most 300, a quota that AWS does not raise.

    - `integration`: key of the destination in `integrations`.
    - `authorization`: who may call the route, which every route says: `public`, anyone; `iam`, only requests signed by who is allowed `execute-api:Invoke` on the route; or the key of an authorizer in `authorizers`.
    - `scopes`: scopes of which the token must have at least one, up to 10, on a route of a `jwt` authorizer. Without them, an ID token of the same audience is accepted too.
    - `throttling`: limit of the route, instead of the one of `throttling`, with both numbers: `rate_limit`, requests a second, and `burst_limit`, the burst above it.
  EOT
  type = map(object({
    integration   = string
    authorization = string
    scopes        = optional(list(string), [])
    throttling = optional(object({
      rate_limit  = number
      burst_limit = number
    }))
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for key in keys(var.routes) : can(regex("^(\\$default|(ANY|DELETE|GET|HEAD|OPTIONS|PATCH|POST|PUT) /\\S*)$", key))])
    error_message = "routes must have only keys that are \"$default\" or a method, a space and a path that starts with \"/\", such as \"GET /orders\". The methods are ANY, DELETE, GET, HEAD, OPTIONS, PATCH, POST and PUT."
  }

  validation {
    condition     = alltrue([for route in var.routes : try(contains(keys(var.integrations), route.integration), false)])
    error_message = "routes[*].integration must be a key of integrations."
  }

  validation {
    condition     = alltrue([for route in var.routes : try(contains(concat(["public", "iam"], keys(var.authorizers)), route.authorization), false)])
    error_message = "routes[*].authorization must be \"public\", \"iam\" or a key of authorizers."
  }

  # Only a token has scopes. A name that is no authorizer is left to the validation above.
  validation {
    condition = alltrue([
      for route in var.routes : length(route.scopes) == 0 ? true : !contains(
        concat(["public", "iam"], [for key, authorizer in var.authorizers : key if authorizer.jwt == null]),
        route.authorization,
      )
    ])
    error_message = "routes[*].scopes is only of a route whose authorization is a jwt authorizer."
  }

  # With a limit of 0, the API answers 429 to every request.
  validation {
    condition = alltrue([
      for route in var.routes : route.throttling == null ? true : try(route.throttling.rate_limit > 0 && route.throttling.burst_limit > 0, false)
    ])
    error_message = "routes[*].throttling.rate_limit and routes[*].throttling.burst_limit must be greater than 0."
  }
}

variable "authorizers" {
  description = <<-EOT
    Authorizers of the routes, by name, with letters, digits, hyphens and underscores, other than `public` and `iam`. A route asks one by naming it in `authorization`, and AWS allows 10 per API, unless it raises the quota. Each one has exactly one of `jwt` and `lambda`.

    - `jwt`: checks the token of a login (JWT) from an OpenID Connect or OAuth 2.0 provider, with no function of your own. Only tokens signed with RSA are accepted.
      - `issuer`: URL of who issues the tokens, with `https://`. API Gateway reads its public keys from there, so it must answer on the internet.
      - `audience`: values of which the `aud` of the token, or its `client_id`, must be one.
      - `identity_source`: where the token is in the request. Defaults to `$request.header.Authorization`.
    - `lambda`: function of your own that decides. The whole `lambda-function` module fits in it, as in `lambda = module.authorizer`: what is not listed below is ignored. `name` and the key of the authorizer have at most 76 characters together.
      - `arn`: ARN of the function, of one of its versions or of one of its aliases.
      - `permission`: whether the module lets the API invoke the function as this authorizer. Set to false for a function of another account, whose owner writes the permission, with `<execution_arn>/authorizers/<ID in authorizer_ids>` as `source_arn`. Defaults to true.
      - `identity_sources`: values of the request that the function decides by, such as `$request.header.x-api-key`. API Gateway refuses a request without one of them, without calling the function. Defaults to `["$request.header.Authorization"]`.
      - `cache_ttl_in_seconds`: how long an answer is kept for the same `identity_sources`, up to 3600 seconds. With it, the module adds `$context.routeKey` to them, so that a yes to one route is not a yes to the others. Defaults to 0, which asks the function about every request.
      - `payload_format_version`: format of the event that the function receives, `2.0` or `1.0`. Defaults to `2.0`.
      - `simple_responses`: whether the function answers `{"isAuthorized": true}` or `false`, which only format `2.0` takes. Set to false for one that returns an IAM policy, as format `1.0` requires. Defaults to true.
      - `timeout`: timeout of the function, in seconds. With it, `plan` warns when the function may run longer than the 10 seconds the API waits for it.
  EOT
  type = map(object({
    jwt = optional(object({
      issuer          = string
      audience        = list(string)
      identity_source = optional(string, "$request.header.Authorization")
    }))
    lambda = optional(object({
      arn                    = string
      permission             = optional(bool, true)
      identity_sources       = optional(list(string), ["$request.header.Authorization"])
      cache_ttl_in_seconds   = optional(number, 0)
      payload_format_version = optional(string, "2.0")
      simple_responses       = optional(bool, true)
      timeout                = optional(number)
    }))
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for key in keys(var.authorizers) : can(regex("^[0-9A-Za-z_-]+$", key))])
    error_message = "authorizers must have only keys with letters, digits, hyphens and underscores."
  }

  validation {
    condition     = length(setintersection(keys(var.authorizers), ["public", "iam"])) == 0
    error_message = "authorizers must have no key \"public\" or \"iam\", which routes[*].authorization reserves."
  }

  validation {
    condition     = alltrue([for authorizer in var.authorizers : (authorizer.jwt == null) != (authorizer.lambda == null)])
    error_message = "authorizers[*] must have exactly one of jwt and lambda."
  }

  validation {
    condition = alltrue([
      for authorizer in var.authorizers : authorizer.jwt == null ? true : try(startswith(authorizer.jwt.issuer, "https://"), false)
    ])
    error_message = "authorizers[*].jwt.issuer must be a URL that starts with \"https://\"."
  }

  # Without one, a token that was issued for anything else would do.
  validation {
    condition     = alltrue([for authorizer in var.authorizers : authorizer.jwt == null ? true : try(length(authorizer.jwt.audience) > 0, false)])
    error_message = "authorizers[*].jwt.audience must have at least one value."
  }

  validation {
    condition = alltrue([
      for authorizer in var.authorizers : authorizer.lambda == null ? true : can(regex("^arn:aws[a-z-]*:lambda:[a-z0-9-]+:[0-9]{12}:function:[0-9A-Za-z_-]+(:(\\$LATEST|[0-9A-Za-z_-]+))?$", authorizer.lambda.arn))
    ])
    error_message = "authorizers[*].lambda.arn must be the ARN of a function, of one of its versions or of one of its aliases, such as \"arn:aws:lambda:us-east-1:123456789012:function:authorizer\"."
  }

  # As in integrations: the statement_id of the permission of the function takes 100 characters.
  validation {
    condition = alltrue([
      for key, authorizer in var.authorizers : authorizer.lambda == null ? true : length("${var.name}${key}") <= 76
    ])
    error_message = "authorizers keys of a function must have at most 76 characters minus the ones of name, so that the statement_id of its permission fits in 100."
  }

  validation {
    condition = alltrue([
      for authorizer in var.authorizers : authorizer.lambda == null ? true : (
        authorizer.lambda.cache_ttl_in_seconds >= 0 && authorizer.lambda.cache_ttl_in_seconds <= 3600 && floor(authorizer.lambda.cache_ttl_in_seconds) == authorizer.lambda.cache_ttl_in_seconds
      )
    ])
    error_message = "authorizers[*].lambda.cache_ttl_in_seconds must be a whole number from 0, which keeps no answer, to 3600."
  }

  # The answers are kept by these values and the route: without one of the caller, the answer to one would be the answer to all.
  validation {
    condition = alltrue([
      for authorizer in var.authorizers : authorizer.lambda == null ? true : authorizer.lambda.cache_ttl_in_seconds <= 0 ? true : length(setsubtract(authorizer.lambda.identity_sources, ["$context.routeKey"])) > 0
    ])
    error_message = "authorizers[*].lambda.identity_sources must name what identifies the caller, such as \"$request.header.Authorization\", with cache_ttl_in_seconds above 0."
  }

  validation {
    condition = alltrue([
      for authorizer in var.authorizers : authorizer.lambda == null ? true : !authorizer.lambda.simple_responses || authorizer.lambda.payload_format_version == "2.0"
    ])
    error_message = "authorizers[*].lambda.simple_responses is only of payload_format_version \"2.0\": with \"1.0\", set it to false, and have the function answer with an IAM policy."
  }
}

variable "throttling" {
  description = <<-EOT
    Limit of the requests of each route without its own in `routes`. It is not a limit of the whole API: with several routes, each one takes up to this much, within the quota that all APIs of the account share in the region. AWS applies it as a target, not as a guarantee, and answers 429 above it.

    - `rate_limit`: requests a second. Defaults to 1000.
    - `burst_limit`: requests of a burst above the rate. Defaults to 500.
  EOT
  type = object({
    rate_limit  = optional(number, 1000)
    burst_limit = optional(number, 500)
  })
  default  = {}
  nullable = false

  # With a limit of 0, the API answers 429 to every request.
  validation {
    condition     = var.throttling.rate_limit > 0 && var.throttling.burst_limit > 0
    error_message = "throttling.rate_limit and throttling.burst_limit must be greater than 0."
  }
}

variable "access_logs" {
  description = <<-EOT
    Access logs of the API, one line for each request, in the log group `/aws/apigateway/<name>`. By default they are on, kept for 30 days and written in JSON, with the request ID, source IP, time, method, route, status, size, latencies and the error messages of the integration and of the authorizer. Neither the path, the query string nor the claims of the token are written, which may carry personal data.

    Turning them on or off recreates the stage, and the API is offline for a moment: the AWS provider cannot turn them off in place.

    - `enabled`: whether the API writes them. Defaults to true.
    - `retention_in_days`: days CloudWatch keeps them, of the ones it takes, or 0 to keep them forever. Defaults to 30.
    - `kms_key_arn`: ARN of a KMS key that encrypts the log group, whose key policy must let CloudWatch Logs use it. Defaults to the encryption of CloudWatch.
    - `format`: format of each line, instead of the one of the module, with `$context.requestId` and in up to 3072 characters.
  EOT
  type = object({
    enabled           = optional(bool, true)
    retention_in_days = optional(number, 30)
    kms_key_arn       = optional(string)
    format            = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition = contains(
      [0, 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653],
      var.access_logs.retention_in_days
    )
    error_message = "access_logs.retention_in_days must be 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288 or 3653, or 0 to keep the logs forever."
  }

  validation {
    condition     = var.access_logs.kms_key_arn == null ? true : can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.access_logs.kms_key_arn))
    error_message = "access_logs.kms_key_arn must be the ARN of a KMS key, and not of an alias, such as \"arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555\", or null."
  }

  validation {
    condition     = var.access_logs.format == null ? true : strcontains(var.access_logs.format, "$context.requestId") && length(var.access_logs.format) <= 3072
    error_message = "access_logs.format must have \"$context.requestId\", which AWS requires, and at most 3072 characters, or be null."
  }
}

variable "execute_api_endpoint" {
  description = "Whether the API answers at the address that AWS gives it, `https://<id>.execute-api.<region>.amazonaws.com`, the one of the `url` output. Null, the default, keeps it. Set to false for an API reached only through a custom domain."
  type        = bool
  default     = null
}

variable "ip_address_type" {
  description = "IP addresses the API takes requests on: `ipv4`, or `dualstack` for IPv4 and IPv6."
  type        = string
  default     = "ipv4"
  nullable    = false

  validation {
    condition     = contains(["ipv4", "dualstack"], var.ip_address_type)
    error_message = "ip_address_type must be \"ipv4\" or \"dualstack\"."
  }
}

variable "detailed_metrics" {
  description = "Whether CloudWatch keeps metrics of each route, besides the ones of the whole API, which it charges for."
  type        = bool
  default     = false
  nullable    = false
}

variable "tags" {
  description = "Tags of the API, of the stage and of the log group, which are all the module creates that takes tags."
  type        = map(string)
  default     = {}
  nullable    = false
}
