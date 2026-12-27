locals {
  # What each subtype of service requires, by the names AWS gives the parameters.
  service_parameters = {
    "AppConfig-GetConfiguration"       = ["Application", "ClientId", "Configuration", "Environment"]
    "EventBridge-PutEvents"            = ["Detail", "DetailType", "Source"]
    "Kinesis-PutRecord"                = ["Data", "PartitionKey", "StreamName"]
    "SQS-DeleteMessage"                = ["QueueUrl", "ReceiptHandle"]
    "SQS-PurgeQueue"                   = ["QueueUrl"]
    "SQS-ReceiveMessage"               = ["QueueUrl"]
    "SQS-SendMessage"                  = ["MessageBody", "QueueUrl"]
    "StepFunctions-StartExecution"     = ["StateMachineArn"]
    "StepFunctions-StartSyncExecution" = ["StateMachineArn"]
    "StepFunctions-StopExecution"      = ["ExecutionArn"]
  }

  # The ARN of a function, of a version or of an alias. The character class leaves out $LATEST, which
  # AWS refuses as the qualifier of a permission.
  function_arn = "^arn:aws[a-z-]*:lambda:[a-z0-9-]+:[0-9]{12}:function:[0-9A-Za-z_-]+(:[0-9A-Za-z_-]+)?$"
}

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
    Destinations of the routes, by name, with letters, digits, hyphens and underscores, each one with exactly one of `lambda`, `load_balancer`, `service_discovery`, `http` and `service`. Routes that name the same one share its destination, its timeout and its changes to requests and answers. Renaming one of a function deletes its permission and creates another, so the function may refuse the API for a moment. Changing a destination from or to `lambda` or `service`, or the action of a service, recreates the route, which is offline for a moment. `load_balancer` and `service_discovery` are in the private network, and require `vpc_link` or `vpc_link_id`.

    - `lambda`: function that the routes invoke. The whole `lambda-function` module fits in it, as in `lambda = module.orders`: what is not listed below is ignored. `name` and the key of the integration have at most 76 characters together.
      - `arn`: ARN of the function, of one of its versions or of one of its aliases. One that ends in `:$LATEST` is refused, because AWS takes no permission for it: the ARN of the function already runs `$LATEST`.
      - `permission`: whether the module lets the API invoke the function. Set to false for a function of another account, whose owner writes the permission, with `<execution_arn>/*/*` as `source_arn`. Defaults to true.
      - `payload_format_version`: format of the event that the function receives, `2.0` or `1.0`. Defaults to `2.0`.
      - `timeout`: timeout of the function, in seconds. With it, `plan` warns when the function may run longer than the API waits for its answer.
    - `load_balancer`: listener of an internal Application or Network Load Balancer, which the routes forward the request to, through the VPC link, with its method.
      - `listener_arn`: ARN of the listener, such as the output `https_listener_arn` of the `load-balancer` module.
      - `port`: port of the listener, for the rules of `security_group`. Defaults to 443: set it when the listener is on another port.
      - `server_name`: name on the certificate of the listener, which it requires when it speaks HTTPS. With it, the API speaks HTTPS, checks the name on the certificate and sends it in the `Host` header, so a rule of the listener by host matches it. The certificate must be from a public authority: with a self-signed one, or with one from a private authority, the `apply` succeeds and the requests fail. Without it, the API speaks plain HTTP, inside the VPC.
      - `security_group`: `{ id = <ID of the security group of the load balancer> }`. When the module creates the VPC link, it writes the rule that lets the link out to that group on `port`, and the one that lets it in. Declare it in only one of the integrations on the same load balancer and port, or AWS refuses the second rule. Without it, or with `vpc_link_id`, write the rules yourself: out of the group of the link, and into the one of the load balancer, if it has one.
    - `service_discovery`: service of AWS Cloud Map where containers register, which the routes forward the request to through the VPC link, with no load balancer.
      - `arn`: ARN of the service, such as the output `service_discovery_arn` of the `ecs-service` module. A query string, such as `?stage=prod`, picks the instances with that attribute.
      The module writes no rule for it: the group of the link needs an egress rule to the containers, and theirs an ingress rule from it. The `ecs-service` module writes both, with `service_discovery.security_group = { id = <output vpc_link_security_group_id> }`. During a deployment, ECS may stop a task while the API still sends it requests, for a few seconds, and they answer 503 (https://github.com/aws/containers-roadmap/issues/1639). To lose fewer, keep the application answering for a while after its `SIGTERM`, with a generous `stop_timeout`, or put a load balancer in front.
    - `http`: public URL that the routes forward the request to, with its method.
      - `url`: URL of the destination, with `https://`. Path parameters of the route fill the ones in braces: with `https://example.com/{proxy}` on the route `ANY /docs/{proxy+}`, `/docs/a/b` goes to `https://example.com/a/b`.
    - `service`: action of an AWS service that the routes run directly, with no function in the middle. The caller receives the answer of the service: SQS answers in XML, and EventBridge answers 200 even when an entry fails, which only `FailedEntryCount` in the answer tells.
      - `subtype`: the action: `AppConfig-GetConfiguration`, `EventBridge-PutEvents`, `Kinesis-PutRecord`, `SQS-DeleteMessage`, `SQS-PurgeQueue`, `SQS-ReceiveMessage`, `SQS-SendMessage`, `StepFunctions-StartExecution`, `StepFunctions-StartSyncExecution` or `StepFunctions-StopExecution`.
      - `role_arn`: ARN of the role, with the permission for the action, that API Gateway assumes to run it. Its trust policy lets `apigateway.amazonaws.com` assume it, with no condition on `aws:SourceAccount` or `aws:SourceArn`: API Gateway sends neither, and could not assume it. Whoever applies needs `iam:PassRole` on it.
      - `parameters`: parameters of the action, by the names AWS gives them, each one a constant or a value of the request, such as `$request.body` or `$request.header.x-id`. These are required: `QueueUrl` for the SQS actions, along with `MessageBody` to send and `ReceiptHandle` to delete; `Detail`, `DetailType` and `Source` for EventBridge; `StreamName`, `Data` and `PartitionKey` for Kinesis; `StateMachineArn` to start an execution and `ExecutionArn` to stop one; `Application`, `Environment`, `Configuration` and `ClientId` for AppConfig. A FIFO queue also asks for `MessageGroupId`, and for `MessageDeduplicationId` unless it deduplicates by content. Changing them or `role_arn` recreates the integration and the route: AWS refuses an update without every parameter, and the AWS provider sends only what changed.
    - `timeout_in_seconds`: how long the API waits for the answer, from 0.05 to 30 seconds, with at most 3 decimal places. Defaults to 30.
    - `request_parameters`: changes to the request before it reaches the destination, keyed as AWS writes them: `append:header.<name>`, `overwrite:header.<name>` or `remove:header.<name>`, the same three for `querystring.<name>`, or `overwrite:path`. A value is a constant, or one of the request or of the authorizer, such as `$context.authorizer.claims.sub`, and the value of a `remove` is `''`, as in `"remove:header.x-internal" = "''"`. AWS reserves some headers, such as `Authorization`. Not with `service`, nor on the `Host` header with `load_balancer.server_name`, which writes it.
    - `response_parameters`: changes to the answer of the destination, by the status code it answers with, from 200 to 599, such as `{ "404" = { "overwrite:statuscode" = "410" } }`. The keys are `append:header.<name>`, `overwrite:header.<name>`, `remove:header.<name>` and `overwrite:statuscode`. Changing the ones of a status code that already has some may take two `apply`: the first one can remove them, and the second writes them. Not with `service`.
  EOT
  type = map(object({
    lambda = optional(object({
      arn                    = string
      permission             = optional(bool, true)
      payload_format_version = optional(string, "2.0")
      timeout                = optional(number)
    }))
    load_balancer = optional(object({
      listener_arn   = string
      port           = optional(number, 443)
      server_name    = optional(string)
      security_group = optional(object({ id = string }))
    }))
    service_discovery = optional(object({
      arn = string
    }))
    http = optional(object({
      url = string
    }))
    service = optional(object({
      subtype    = string
      role_arn   = string
      parameters = map(string)
    }))
    timeout_in_seconds  = optional(number, 30)
    request_parameters  = optional(map(string), {})
    response_parameters = optional(map(map(string)), {})
  }))
  nullable = false

  validation {
    condition     = alltrue([for key in keys(var.integrations) : can(regex("^[0-9A-Za-z_-]+$", key))])
    error_message = "integrations must have only keys with letters, digits, hyphens and underscores."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : length([
        for destination in [integration.lambda, integration.load_balancer, integration.service_discovery, integration.http, integration.service] : true if destination != null
      ]) == 1
    ])
    error_message = "integrations[*] must have exactly one destination: lambda, load_balancer, service_discovery, http or service."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.lambda == null ? true : can(regex(local.function_arn, integration.lambda.arn))
    ])
    error_message = "integrations[*].lambda.arn must be the ARN of a function, of one of its versions or of one of its aliases, such as \"arn:aws:lambda:us-east-1:123456789012:function:orders\". Not with \":$LATEST\", which AWS refuses in a permission: the ARN of the function already runs it."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.load_balancer == null ? true : can(regex("^arn:aws[a-z-]*:elasticloadbalancing:[a-z0-9-]+:[0-9]{12}:listener/(app|net)/.+$", integration.load_balancer.listener_arn))
    ])
    error_message = "integrations[*].load_balancer.listener_arn must be the ARN of a listener of an Application or Network Load Balancer, such as \"arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2\". A null usually comes from a load balancer that does not have the listener, such as the output https_listener_arn of a load-balancer module without https."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.load_balancer == null ? true : integration.load_balancer.security_group == null ? true : integration.load_balancer.security_group.id != null
    ])
    error_message = "integrations[*].load_balancer.security_group.id must be the ID of the security group of the load balancer. To have no rule written, leave out the whole security_group."
  }

  # Checked once the IDs are known, which they are when the load balancer already exists.
  validation {
    condition = var.vpc_link == null ? true : length(distinct([
      for integration in var.integrations : jsonencode([integration.load_balancer.security_group.id, integration.load_balancer.port])
      if integration.load_balancer == null ? false : integration.load_balancer.security_group != null
      ])) == length([
      for integration in var.integrations : true
      if integration.load_balancer == null ? false : integration.load_balancer.security_group != null
    ])
    error_message = "integrations[*].load_balancer.security_group must be declared in only one of the integrations on the same load balancer and port: the module writes one rule in each group, and AWS refuses a second one."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service_discovery == null ? true : can(regex("^arn:aws[a-z-]*:servicediscovery:[a-z0-9-]+:[0-9]{12}:service/srv-[a-z0-9]+(\\?.*)?$", integration.service_discovery.arn))
    ])
    error_message = "integrations[*].service_discovery.arn must be the ARN of a service of AWS Cloud Map, such as \"arn:aws:servicediscovery:us-east-1:123456789012:service/srv-utcrh6wavdkggqtk\". A null usually comes from a service that registers in none, such as the output service_discovery_arn of an ecs-service module without service_discovery."
  }

  validation {
    condition = var.vpc_link != null || var.vpc_link_id != null ? true : alltrue([
      for integration in var.integrations : integration.load_balancer == null && integration.service_discovery == null
    ])
    error_message = "integrations[*].load_balancer and integrations[*].service_discovery are in the private network: set vpc_link, to create a link to it, or vpc_link_id, to use one that exists."
  }

  # Over HTTP, the requests would cross the internet in clear.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.http == null ? true : can(regex("^https://\\S+$", integration.http.url))
    ])
    error_message = "integrations[*].http.url must be a URL that starts with \"https://\"."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations :
      integration.timeout_in_seconds >= 0.05 && integration.timeout_in_seconds <= 30 && tonumber(format("%.3f", integration.timeout_in_seconds)) == integration.timeout_in_seconds
    ])
    error_message = "integrations[*].timeout_in_seconds must be from 0.05 to 30, with at most 3 decimal places."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : can(local.service_parameters[integration.service.subtype])
    ])
    error_message = "integrations[*].service.subtype must be one of: ${join(", ", keys(local.service_parameters))}."
  }

  # Only the names are read, so that a value known at the apply does not defer the check. A subtype
  # that is not one of them is left to the validation above.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : alltrue([
        for name in try(local.service_parameters[integration.service.subtype], []) : contains(keys(coalesce(integration.service.parameters, {})), name)
      ])
    ])
    error_message = "integrations[*].service.parameters must have every parameter that its subtype requires. Missing: ${join(", ", flatten([
      for key, integration in var.integrations : [
        for name in try(local.service_parameters[integration.service.subtype], []) : "${name} of ${key}"
        if !contains(keys(coalesce(integration.service.parameters, {})), name)
      ] if integration.service != null
    ]))}."
  }

  # A null comes from an output with no value, and would reach AWS as a parameter that is not there.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : alltrue([
        for name, value in coalesce(integration.service.parameters, {}) : value != null
        if contains(try(local.service_parameters[integration.service.subtype], []), name)
      ])
    ])
    error_message = "integrations[*].service.parameters must give a value, not null, to every parameter that its subtype requires."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/.+$", integration.service.role_arn))
    ])
    error_message = "integrations[*].service.role_arn must be the ARN of an IAM role, such as \"arn:aws:iam::123456789012:role/api\"."
  }

  # What the service receives is in parameters, and the provider would send them as changes to it.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : length(integration.request_parameters) == 0 && length(integration.response_parameters) == 0
    ])
    error_message = "integrations[*].request_parameters and integrations[*].response_parameters are not of service: write what the service receives in service.parameters."
  }

  # Both write the Host header, and one would silently take the place of the other. Header names are not
  # case sensitive.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.load_balancer == null ? true : integration.load_balancer.server_name == null ? true : !anytrue([
        for name in keys(integration.request_parameters) : contains(["append:header.host", "overwrite:header.host", "remove:header.host"], lower(name))
      ])
    ])
    error_message = "integrations[*].request_parameters must not write the Host header with load_balancer.server_name, which writes it: drop \"overwrite:header.Host\" and the like."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : alltrue([
        for status in keys(integration.response_parameters) : can(regex("^[2-5][0-9][0-9]$", status))
      ])
    ])
    error_message = "integrations[*].response_parameters must have only keys that are status codes from 200 to 599, such as \"404\"."
  }

  # The provider sends nothing for a status code without a change, and reads none back, so every plan
  # after would show it again.
  validation {
    condition = alltrue([
      for integration in var.integrations : alltrue([
        for status, mappings in integration.response_parameters : mappings == null ? false : length(mappings) > 0
      ])
    ])
    error_message = "integrations[*].response_parameters must give each status code at least one change."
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
    Routes of the API, by `METHOD /path`, such as `GET /orders/{id}`, or `$default`, which takes every request that no other route takes: with `cors`, one that is not public needs a public `OPTIONS /{proxy+}` too. Declare them here or in `contract`, and in only one of the two. The methods are ANY, DELETE, GET, HEAD, OPTIONS, PATCH, POST and PUT. A path may have parameters, such as `{id}`, and end with a greedy one, such as `{proxy+}`. The module creates an integration of AWS for each route, and an API takes at most 300, a quota that AWS does not raise.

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
    condition     = var.contract == null ? length(var.routes) > 0 : length(var.routes) == 0
    error_message = "Declare the routes of the API in routes or in contract: exactly one of the two."
  }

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

  # A $default route takes the OPTIONS request that a browser sends before the others, so a protected
  # one refuses the preflight that the API would otherwise answer on its own. A contract has no
  # $default, because its paths start with "/".
  validation {
    condition = var.cors == null ? true : alltrue([
      for key, route in var.routes : route.authorization == "public" || anytrue([
        for other, preflight in var.routes : other == "OPTIONS /{proxy+}" && preflight.authorization == "public"
      ]) if key == "$default"
    ])
    error_message = "routes must have \"OPTIONS /{proxy+}\" with authorization \"public\" when cors is set and \"$default\" is not public. Before a request of a page of another origin, the browser asks with OPTIONS, without credentials, and \"$default\" takes that request too, and refuses it."
  }
}

variable "contract" {
  description = <<-EOT
    OpenAPI 3.0 or 3.1 document whose operations become routes, in place of `routes`: exactly one of the two. Each operation of `paths` is a route, `METHOD /path`, and its `security`, or the one at the root of the document when it has none, says who may call it: `[]` leaves the route public, and one scheme, named `iam` or as a key of `authorizers`, is its `authorization`, with the scopes of a `jwt` one. Components, parameters, bodies and responses are not read: the API validates no request against the document. `servers` is ignored.

    The document must be known at `plan`, as a `file()` is, so it cannot take the ARN of a resource of the same configuration: the destinations come from `integrations`. In YAML, of a path written twice, only the last one counts, with no warning.

    - `openapi`: text of the document, in JSON or YAML. An `x-amazon-apigateway-` extension is refused.
    - `integration`: key of `integrations` that the operations call.
    - `operations`: what differs for some of the operations, each named by its `operationId` or by `METHOD /path`.
      - `integration`: key of the destination of the operation, instead of `integration`.
      - `throttling`: limit of its route, instead of the one of `throttling`, with both numbers: `rate_limit`, requests a second, and `burst_limit`, the burst above it.
  EOT
  type = object({
    openapi     = string
    integration = optional(string)
    operations = optional(map(object({
      integration = optional(string)
      throttling = optional(object({
        rate_limit  = number
        burst_limit = number
      }))
    })), {})
  })
  default = null

  # A condition cannot read a local made from its own variable, so each one reads the document again,
  # as local.document does. The operations of the document are the ones local.operations reads.
  validation {
    condition     = var.contract == null ? true : can(regex("^3(\\.|$)", try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi)).openapi))
    error_message = "contract.openapi must be an OpenAPI 3 document, in JSON or YAML, such as one that starts with \"openapi: 3.1.0\"."
  }

  # A text that cannot be read is left to the validation above.
  validation {
    condition = var.contract == null ? true : alltrue([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] :
      document == null ? true : anytrue(flatten([
        for path, item in try(merge(document.paths, {}), {}) : [
          for method in try(keys(item), []) : contains(local.http_methods, method)
        ] if startswith(path, "/")
      ]))
    ])
    error_message = "contract.openapi must have at least one operation in paths."
  }

  # What is neither an operation nor a field of a path would give no route, without a word.
  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          can(regex("^/\\S*$", path)),
          [
            for field in try(keys(item), []) :
            contains(concat(local.http_methods, ["$ref", "description", "parameters", "servers", "summary"]), field) || startswith(field, "x-")
          ],
        ] if !startswith(path, "x-")
      ]
    ]))
    error_message = "contract.openapi must have in paths only paths that start with \"/\", without spaces, and in each path only the operations delete, get, head, options, patch, post and put, besides summary, description, servers, parameters and x- extensions."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          can(keys(item)),
          [for method, operation in try(merge(item, {}), {}) : can(keys(operation)) if contains(local.http_methods, method)],
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must write each path, and each of its operations, as a mapping, such as get: {}: what is written in another form would be lost, with its security."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for field, value in try(merge(item, {}), {}) :
          field != "$ref" && !(contains(local.http_methods, field) && can(value["$ref"]))
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must write each path and each operation in the document itself: the module follows no $ref, so what the other one declares, such as its security, would be lost. Bundle the document into one file first."
  }

  # Only a key is an annotation: in JSON, only a key is followed by a colon.
  validation {
    condition = var.contract == null ? true : length(regexall(
      "\"x-amazon-apigateway-[^\"\\\\]*\":",
      jsonencode(try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)),
    )) == 0
    error_message = "contract.openapi has an x-amazon-apigateway- extension, which this module would ignore. For an API whose document carries its integrations, use the api-gateway-rest module. To keep this one, remove the extensions and declare the destinations in integrations."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for name in keys(var.contract.operations) : length(flatten([
          for path, item in try(merge(document.paths, {}), {}) : [
            for method, operation in try(merge(item, {}), {}) : method
            if contains(local.http_methods, method) && (name == "${upper(method)} ${path}" || name == try(operation.operationId, null))
          ] if startswith(path, "/")
        ])) == 1
      ]
    ]))
    error_message = "contract.operations must have only keys that are the operationId or the \"METHOD /path\" of one operation of the contract."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) :
          !(contains(keys(var.contract.operations), "${upper(method)} ${path}") && contains(keys(var.contract.operations), try(operation.operationId, "")))
          if contains(local.http_methods, method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.operations must name each operation once, by its operationId or by its \"METHOD /path\", and not by both."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for own in [try(var.contract.operations[operation.operationId].integration, var.contract.operations["${upper(method)} ${path}"].integration, null)] :
            try(var.integrations[own == null ? var.contract.integration : own], null) != null
          ] if contains(local.http_methods, method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.integration, or contract.operations[*].integration for an operation with its own, must name the destination of every operation, by its key in integrations."
  }

  # With a limit of 0, the API answers 429 to every request.
  validation {
    condition = var.contract == null ? true : alltrue([
      for operation in var.contract.operations : operation.throttling == null ? true : try(operation.throttling.rate_limit > 0 && operation.throttling.burst_limit > 0, false)
    ])
    error_message = "contract.operations[*].throttling.rate_limit and contract.operations[*].throttling.burst_limit must be greater than 0."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : try(operation.security, document.security, null) != null
          if contains(local.http_methods, method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must declare the security of every operation, on it or at the root of the document: a scheme named iam or as a key of authorizers. To leave a route public on purpose, write security: [] on its operation."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for security in [try(operation.security, document.security, null)] :
            security == null || jsonencode(security) == "[]" ? true : try(length(security) == 1 && length(keys(security[0])) == 1, false)
          ] if contains(local.http_methods, method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must have in the security of each operation [] or a list with one scheme, such as [{ iam: [] }]: API Gateway asks one authorizer of a route, and cannot accept either of two."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for requirement in flatten([try(operation.security, document.security, null)]) : [
              for scheme in try(keys(requirement), []) : contains(concat(["iam"], keys(var.authorizers)), scheme)
            ]
          ] if contains(local.http_methods, method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must name in security only iam or a key of authorizers: the name of the scheme is what the route asks, whatever components.securitySchemes says about it."
  }

  # What is not read as a text would be dropped, and the route would ask for no scope at all.
  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for requirement in flatten([try(operation.security, document.security, null)]) : [
              for scopes in try(values(requirement), []) :
              try(alltrue([for scope in concat(scopes, []) : length(tostring(scope)) > 0]), false)
            ]
          ] if contains(local.http_methods, method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must give each scheme in security its list of scopes, each one a text, such as iam: [] or login: [orders/read]. Mind that [orders: read], with a space, is not a text."
  }

  # Only a token has scopes.
  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for requirement in flatten([try(operation.security, document.security, null)]) : [
              for scheme, scopes in try(merge(requirement, {}), {}) :
              !contains(concat(["iam"], [for key, authorizer in var.authorizers : key if authorizer.jwt == null]), scheme)
              if length(try(compact(flatten([scopes])), [])) > 0
            ]
          ] if contains(local.http_methods, method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must give scopes only to the scheme of a jwt authorizer: leave the list of any other one empty, such as iam: []."
  }
}

variable "authorizers" {
  description = <<-EOT
    Authorizers of the routes, by name, with letters, digits, hyphens and underscores, other than `public` and `iam`. A route asks one by naming it in `authorization`, or in the `security` of its operation in `contract`, and AWS allows 10 per API, unless it raises the quota. Each one has exactly one of `jwt` and `lambda`.

    - `jwt`: checks the token of a login (JWT) from an OpenID Connect or OAuth 2.0 provider, with no function of your own. Only tokens signed with RSA are accepted.
      - `issuer`: URL of who issues the tokens, with `https://`. API Gateway reads its public keys from there, so it must answer on the internet.
      - `audience`: values of which the `aud` of the token, or its `client_id`, must be one.
      - `identity_source`: where the token is in the request. Defaults to `$request.header.Authorization`.
    - `lambda`: function of your own that decides. The whole `lambda-function` module fits in it, as in `lambda = module.authorizer`: what is not listed below is ignored. `name` and the key of the authorizer have at most 76 characters together.
      - `arn`: ARN of the function, of one of its versions or of one of its aliases. One that ends in `:$LATEST` is refused, because AWS takes no permission for it: the ARN of the function already runs `$LATEST`.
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
      for authorizer in var.authorizers : authorizer.lambda == null ? true : can(regex(local.function_arn, authorizer.lambda.arn))
    ])
    error_message = "authorizers[*].lambda.arn must be the ARN of a function, of one of its versions or of one of its aliases, such as \"arn:aws:lambda:us-east-1:123456789012:function:authorizer\". Not with \":$LATEST\", which AWS refuses in a permission: the ARN of the function already runs it."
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

variable "cors" {
  description = <<-EOT
    Lets pages of other origins call the API from a browser (CORS), or null to allow none. The API then answers the preflight `OPTIONS` request of the browser on its own, and ignores the CORS headers that a destination returns.

    A `$default` route takes the preflight too, and refuses it when it is not public: then `routes` must have `OPTIONS /{proxy+}` with `authorization = "public"`, on any integration.

    A route of `ANY` matches `OPTIONS` too, so one that is not public may refuse the preflight of its path: then add a public `OPTIONS` route of the same path, on any integration, such as `OPTIONS /orders/{proxy+}` for `ANY /orders/{proxy+}`.

    - `allow_origins`: origins of the pages, such as `https://shop.example.com`, or `*` for any.
    - `allow_methods`: methods the pages may use, or `*`. Defaults to none.
    - `allow_headers`: headers the pages may send, or `*`. Defaults to none.
    - `expose_headers`: headers of the answer that the pages may read. Defaults to none.
    - `max_age_in_seconds`: how long the browser keeps the answer to a preflight.
    - `allow_credentials`: whether the pages may send cookies and other credentials, which the origin `*` does not allow. Defaults to false.
  EOT
  type = object({
    allow_origins      = list(string)
    allow_methods      = optional(list(string), [])
    allow_headers      = optional(list(string), [])
    expose_headers     = optional(list(string), [])
    max_age_in_seconds = optional(number)
    allow_credentials  = optional(bool, false)
  })
  default = null

  validation {
    condition     = var.cors == null ? true : try(length(var.cors.allow_origins) > 0, false)
    error_message = "cors.allow_origins must have at least one origin, such as \"https://shop.example.com\", or \"*\" for any."
  }

  # AWS refuses the two, and a browser sends no credentials to an answer that lets any origin in.
  validation {
    condition     = var.cors == null ? true : !var.cors.allow_credentials ? true : var.cors.allow_origins == null ? true : !contains(var.cors.allow_origins, "*")
    error_message = "cors.allow_credentials is refused with the origin \"*\": list in cors.allow_origins the origins of the pages that send credentials."
  }
}

variable "throttling" {
  description = <<-EOT
    Limit of the requests of each route without its own in `routes` or in `contract`. It is not a limit of the whole API: with several routes, each one takes up to this much, within the quota that all APIs of the account share in the region: 10,000 requests a second in most regions, unless AWS raised it. AWS applies it as a target, not as a guarantee, and answers 429 above it.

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

    Turning them on or off recreates the stage, and the mapping of `domain` with it, and the API is offline for a moment: the AWS provider cannot turn them off in place.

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

variable "vpc_link" {
  description = <<-EOT
    Creates a VPC link to the private network, through which the `load_balancer` and `service_discovery` integrations go, with a security group of its own, named `<name>-vpc-link`, which lets no traffic in. Leave it out and set `vpc_link_id` to use a link that exists. AWS takes links only in some availability zones of a region, 10 per region, and turns one off after 60 days without traffic: the requests then fail for a few minutes, while it comes back. Changing the subnets creates a new link before the old one goes.

    - `vpc_id`: ID of the VPC.
    - `subnet_ids`: IDs of the subnets where the link has its addresses, private ones, in two or more zones to outlive the loss of one.
  EOT
  type = object({
    vpc_id     = string
    subnet_ids = list(string)
  })
  default = null

  validation {
    condition     = var.vpc_link == null ? true : can(regex("^vpc-[0-9a-z]+$", var.vpc_link.vpc_id))
    error_message = "vpc_link.vpc_id must be the ID of a VPC, such as \"vpc-0123456789abcdef0\"."
  }

  validation {
    condition     = var.vpc_link == null ? true : try(length(var.vpc_link.subnet_ids) > 0, false)
    error_message = "vpc_link.subnet_ids must have at least one subnet of the VPC."
  }
}

variable "vpc_link_id" {
  description = "ID of a VPC link that exists, such as the output `vpc_link_id` of another API, in place of `vpc_link`, or null. The module then writes no rule in a security group, so that two APIs behind the same load balancer do not write the same one: whoever creates the link writes them, as an API of this module does for its integrations with `load_balancer.security_group`."
  type        = string
  default     = null

  validation {
    condition     = var.vpc_link_id == null ? true : var.vpc_link == null
    error_message = "vpc_link_id and vpc_link are alternatives: set vpc_link_id to use a link that exists, or vpc_link to create one."
  }
}

variable "domain" {
  description = <<-EOT
    Custom domain the API answers at, or null for none. With it, the address that AWS gives the API closes, unless `execute_api_endpoint` is true, and the `url` and `host` outputs are those of the domain. The module writes no DNS record: the alias to a domain that it creates takes the `dns_name` and `zone_id` outputs.

    - `name`: the domain, such as `api.example.com`, in lowercase and without a final dot. `*.example.com` takes every name under `example.com`: it needs a certificate of ACM validated by DNS or by email, and `url` and `host` then keep the `*`, in whose place callers put any name.
    - `path`: path of the domain that leads to the API, such as `shop` or `shop/v1`, with no slash at either end. Defaults to `""`, the whole domain. Each API on a domain takes a path of its own.
    - `certificate`: `{ arn = <ARN of a certificate> }`. With it, the module creates the domain: regional, with TLS 1.2 and with the IP addresses of `ip_address_type`. The certificate is from ACM, in the region of the API, already issued and covering `name`: a server certificate of IAM, which the `load-balancer` module also takes, does not serve.
    - `mutual_tls`: asks every client for a certificate that the truststore trusts (mutual TLS). Only with `certificate`, because it is a setting of the domain. The address of AWS asks for none, so keep it closed.
      - `truststore_uri`: `s3://<bucket>/<key>` of the PEM file with the certificate authorities that the domain trusts.
      - `truststore_version`: version of that object, in a bucket with versioning.
      - `ownership_verification_certificate_arn`: ARN of a public certificate of ACM for `name`, which proves that the domain is yours, and which AWS requires when `certificate` was imported or issued by a private authority.

    Without `certificate`, the module only maps the API to a domain that exists, which must be regional, of the same account and region, with the security policy `TLS_1_2`. Another API of this module shares its domain with `name = module.<name>.domain_name` and a `path` of its own. The domain lives and dies with the API that creates it: destroying that API, or taking `certificate` off it, deletes the domain, and the addresses of the other APIs on it go with it.
  EOT
  type = object({
    name        = string
    path        = optional(string, "")
    certificate = optional(object({ arn = string }))
    mutual_tls = optional(object({
      truststore_uri                         = string
      truststore_version                     = optional(string)
      ownership_verification_certificate_arn = optional(string)
    }))
  })
  default = null

  validation {
    condition     = var.domain == null ? true : can(regex("^(\\*\\.)?([a-z0-9-]+\\.)+[a-z0-9-]+$", var.domain.name))
    error_message = "domain.name must be a domain name in lowercase, without a final dot, such as \"api.example.com\", or \"*.example.com\" for every name under it."
  }

  validation {
    condition     = var.domain == null ? true : !startswith(var.domain.path, "/") && !endswith(var.domain.path, "/")
    error_message = "domain.path must not start or end with a slash, such as \"shop\" or \"shop/v1\", or be \"\" for the whole domain."
  }

  validation {
    condition     = var.domain == null ? true : var.domain.mutual_tls == null ? true : var.domain.certificate != null
    error_message = "domain.mutual_tls is only taken with domain.certificate: a domain that exists keeps its own."
  }

  validation {
    condition     = var.domain == null ? true : var.domain.certificate == null ? true : can(regex("^arn:aws[a-z-]*:acm:[a-z0-9-]+:[0-9]{12}:certificate/.+$", var.domain.certificate.arn))
    error_message = "domain.certificate.arn must be the ARN of a certificate of ACM, such as \"arn:aws:acm:us-east-1:123456789012:certificate/11111111-2222-3333-4444-555555555555\". A server certificate of IAM does not serve."
  }
}

variable "execute_api_endpoint" {
  description = "Whether the API answers at the address that AWS gives it, `https://<id>.execute-api.<region>.amazonaws.com`. Null, the default, keeps it open without `domain` and closes it with one, so that callers reach the API only through the domain. Set to true to keep it open with `domain`, such as for a content delivery network whose origin is that address, and to false to close it without `domain`, for a domain mapped outside of the module."
  type        = bool
  default     = null
}

variable "ip_address_type" {
  description = "IP addresses the API takes requests on: `ipv4`, or `dualstack` for IPv4 and IPv6. A domain that the module creates takes the same."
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
  description = "Tags of the API, of the stage, of the log group, of the domain that the module creates, of the VPC link and of its security group."
  type        = map(string)
  default     = {}
  nullable    = false
}
