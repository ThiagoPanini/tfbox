locals {
  # What each subtype of service requires, by the names AWS gives the parameters, what else it takes, and what is not
  # text. document.tf has these tables too, from which it writes the templates: tests/services.tftest.hcl keeps the two
  # equal.
  service_parameters = {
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
  optional_parameters = {
    "EventBridge-PutEvents"            = ["EventBusName", "Resources", "Time", "TraceHeader"]
    "Kinesis-PutRecord"                = ["ExplicitHashKey", "SequenceNumberForOrdering"]
    "SQS-ReceiveMessage"               = ["AttributeNames", "MaxNumberOfMessages", "MessageAttributeNames", "ReceiveRequestAttemptId", "VisibilityTimeout", "WaitTimeSeconds"]
    "SQS-SendMessage"                  = ["DelaySeconds", "MessageAttributes", "MessageDeduplicationId", "MessageGroupId", "MessageSystemAttributes"]
    "StepFunctions-StartExecution"     = ["Input", "Name", "TraceHeader"]
    "StepFunctions-StartSyncExecution" = ["Input", "Name", "TraceHeader"]
    "StepFunctions-StopExecution"      = ["Cause", "Error"]
  }
  # The types of https://docs.aws.amazon.com/apigateway/latest/developerguide/supported-gateway-response-types.html.
  gateway_response_types = [
    "ACCESS_DENIED", "API_CONFIGURATION_ERROR", "AUTHORIZER_CONFIGURATION_ERROR", "AUTHORIZER_FAILURE",
    "BAD_REQUEST_BODY", "BAD_REQUEST_PARAMETERS", "DEFAULT_4XX", "DEFAULT_5XX", "EXPIRED_TOKEN",
    "INTEGRATION_FAILURE", "INTEGRATION_TIMEOUT", "INVALID_API_KEY", "INVALID_SIGNATURE",
    "MISSING_AUTHENTICATION_TOKEN", "QUOTA_EXCEEDED", "REQUEST_TOO_LARGE", "RESOURCE_NOT_FOUND", "THROTTLED",
    "UNAUTHORIZED", "UNSUPPORTED_MEDIA_TYPE", "WAF_FILTERED",
  ]

  number_parameters = ["DelaySeconds", "MaxNumberOfMessages", "Time", "VisibilityTimeout", "WaitTimeSeconds"]
  json_parameters   = ["AttributeNames", "MessageAttributeNames", "MessageAttributes", "MessageSystemAttributes", "Resources"]

  # The ARN of a function, of a version or of an alias. The character class leaves out $LATEST, which
  # AWS refuses as the qualifier of a permission.
  function_arn = "^arn:aws[a-z-]*:lambda:[a-z0-9-]+:[0-9]{12}:function:[0-9A-Za-z_-]+(:[0-9A-Za-z_-]+)?$"

  # What of the request a value may read, without its $. A name has neither spaces, quotes nor braces.
  request_value = "request\\.(body(\\.[^\\s'{}$]+)?|(header|querystring|path)\\.\\$?[^\\s'{}$]+)"
  # A claim of the token may have any name, such as cognito:username. A mapping template ends any other name of $context
  # at a character that is not of these.
  claim_value    = "context\\.authorizer\\.claims\\.[^\\s'{}$]+"
  template_value = "${local.request_value}|${local.claim_value}|context(\\.[0-9A-Za-z_-]+)+|stageVariables\\.[0-9A-Za-z_]+"
  # The field of each operation of a contract, and the method it is.
  method_names = merge({ for method in local.http_methods : method => upper(method) }, { "x-amazon-apigateway-any-method" = "ANY" })
  # What a parameter of JSON takes as it comes: the body, one of its fields or a claim, which a jwt authorizer gives as JSON.
  body_value = "request\\.body(\\.[^\\s'{}$]+)?"
  json_value = "^(\\$(${local.body_value}|${local.claim_value})|\\$\\{(${local.body_value}|${local.claim_value})\\})$"
  # A text that is one value of the request, and nothing else.
  one_template_value = "^(\\$(${local.template_value})|\\$\\{(${local.template_value})\\})$"
}

variable "name" {
  description = "Name of the API, with up to 64 letters, digits, hyphens and underscores. Every name the module derives starts with it. When the module creates the key of a client, only letters, digits and hyphens, starting with a letter, because it also names a CloudFormation stack. Changing it renames the API in place, but recreates the log group of the access logs, which deletes its logs, and the key of each client that the module creates: hand each client its new key. With `vpc_link` and a `load_balancer.security_group`, the routes to that load balancer also fail for a few minutes."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z_-]{1,64}$", var.name))
    error_message = "name must have from 1 to 64 characters, only letters, digits, hyphens and underscores."
  }
}

variable "description" {
  description = "Description of the API."
  type        = string
  default     = ""
  nullable    = false
}

variable "integrations" {
  description = <<-EOT
    Destinations of the routes, by name, with letters, digits, hyphens and underscores, each one with exactly one of `lambda`, `load_balancer`, `http`, `service` and `mock`. No two names may differ only by `-` and `_`, and the one of a function has at most 76 characters minus the ones of `name`. Routes that name the same one share its destination, its timeout and its changes to requests. `load_balancer` is in the private network, and requires `vpc_link` or `vpc_link_id`.

    A load balancer and a URL receive the `Host` header of their own address, not the one the caller used, and on an `iam` route the destination does not receive `Authorization`. In the answer, AWS renames some headers, such as `WWW-Authenticate`, `Date` and `Server`, to `x-amzn-Remapped-<name>`.

    - `lambda`: function that the routes invoke. The whole `lambda-function` module fits in it, as in `lambda = module.orders`: what is not listed below is ignored.
      - `arn`: ARN of the function or of one of its aliases or versions, not with `:$LATEST`.
      - `permission`: whether the module lets the API invoke the function. A function of another account or region takes false, and its owner writes the permission, with `<execution_arn>/*/*` as `source_arn`. Defaults to true.
      - `payload_format_version`: format of the event that the function receives. A REST API only sends `1.0`, so `2.0` is refused.
      - `timeout`: timeout of the function, in seconds, as the `lambda-function` module gives it. With it, `plan` warns when the function may run longer than the API waits for its answer.
    - `load_balancer`: listener of an internal Application or Network Load Balancer, which the routes forward the request to, through the VPC link. The path of the caller is the path at the load balancer.
      - `listener_arn`: ARN of the listener.
      - `port`: port of the listener, which the address and the rules of `security_group` take. Defaults to 443.
      - `server_name`: name on the certificate of the listener, which must be from a public authority. With it, the API speaks HTTPS and checks the certificate. Without it, the API speaks plain HTTP, inside the VPC, with `name` in the `Host` header.
      - `security_group`: `{ id = <ID of the security group of the load balancer> }`. When the module creates the VPC link, it writes the rule that lets the link out to that group on `port`, and the one that lets it in. Declare it in only one of the integrations on the same load balancer and port.
    - `http`: public URL that the routes forward the request to.
      - `url`: URL of the destination, with `https://`. Path parameters of the route fill the ones in braces, so every route of the integration must have each of them: `$default` also answers at `/`, which has none, unless `ANY /` is a route of its own.
    - `service`: action of an AWS service that the routes run directly, with no function in the middle: a `subtype` or an `action`, never both.
      - `subtype`: one of the actions of the `api-gateway` module, with `parameters`, except `AppConfig-GetConfiguration`, which a REST API does not call. The module writes the request to the service, with every text escaped: `EventBridge-PutEvents`, `SQS-SendMessage`, `SQS-ReceiveMessage`, `SQS-DeleteMessage`, `SQS-PurgeQueue`, `Kinesis-PutRecord`, `StepFunctions-StartExecution`, `StepFunctions-StartSyncExecution`, `StepFunctions-StopExecution` or `AppConfig-GetConfiguration`.
      - `parameters`: parameters of the `subtype`, by the names AWS gives them. The required ones must be there, and one set to null is left out. A value is a constant, or one of the request or of the authorizer (`$request.body`, `$request.body.<field>`, `$request.header.<name>`, `$request.querystring.<name>`, `$request.path.<name>`, `$context.<name>` or `$stageVariables.<name>`), or a text with `$${...}` in the middle, such as `order-$${request.path.id}`. A name of `$context` has only letters, digits, `_` and `-`, but the one of a claim, such as `$context.authorizer.claims.cognito:username`. Besides:
        - `QueueUrl` and `Region` are constants. `Region` is that of the API by default, and the only parameter taken with `action`.
        - A number, such as `DelaySeconds`, is a constant or one value of the request.
        - A parameter of JSON, such as `MessageAttributes`, is JSON, as `jsonencode()` writes it, with `$${...}` only inside its texts, or the body or one of its fields, such as `$request.body.attributes`, or, on the routes of a `jwt` authorizer, a claim, such as `$context.authorizer.claims.roles`. Any other value of the request would reach the service as text, which it refuses.
        - `Data`, of Kinesis, is one value, not empty, and never a claim of the token.
      - `action`: in place of `subtype`, any action of any service, as API Gateway writes it, such as `dynamodb:action/PutItem`.
      - `method`: method of the request to the service, with `action`. Defaults to `POST`.
      - `template`: with `action`, the mapping template (VTL) that writes the request to the service, of up to 300 KB, with up to 1,000 turns in a `#foreach`. Without it, the body of the caller reaches the service as it came. Escape every value that comes from the caller, which would otherwise write the request: in a text of JSON with `$util.escapeJavaScript(<value>).replaceAll("\\'", "'")`, and in a form, such as the one SNS takes, with `$util.urlEncode(<value>)`:

        ```hcl
        topic = {
          service = {
            action   = "sns:path//"
            role_arn = module.api_role.arn
            template = "Action=Publish&TopicArn=$util.urlEncode('$${module.topic.arn}')&Message=$util.urlEncode($input.body)"
          }
          request_parameters = { "overwrite:header.Content-Type" = "application/x-www-form-urlencoded" }
        }

        table = {
          service = {
            action   = "dynamodb:action/PutItem"
            role_arn = module.api_role.arn
            template = <<-VTL
              {
                "TableName": "$${module.table.name}",
                "Item": {
                  "id": { "S": "$context.requestId" },
                  "payload": { "S": "$util.escapeJavaScript($input.body).replaceAll("\\'", "'")" }
                }
              }
            VTL
          }
        }
        ```
      - `content_types`: content types of the request that the template takes. The others receive 415. A template takes none of the types of `binary_media_types`. Defaults to `["application/json"]`.
      - `role_arn`: ARN of the role, with the permission for the action, that API Gateway assumes to run it. Its trust policy lets `apigateway.amazonaws.com` assume it, with no condition on `aws:SourceAccount` or `aws:SourceArn`: API Gateway sends neither, and could not assume it. Whoever applies needs `iam:PassRole` on it.
    - `mock`: fixed answer, with nothing behind.
      - `status_code`: status of the answer, from 200 to 599. Defaults to 200.
      - `headers`: headers of the answer, by name. A `Content-Type` among them is the type of the body.
      - `body`: text of the answer, which API Gateway reads as a mapping template, where `$` and `#` have a meaning. Defaults to `""`.
    - `service_discovery`: not taken by a REST API, which does not reach Cloud Map. Declared so that `plan` refuses it instead of dropping it.
    - `timeout_in_seconds`: how long the API waits for the answer, with at most 3 decimal places: from 0.05 to 300 seconds, above 29 only with a higher quota of AWS, or up to 900 with `response_streaming`. A destination that takes longer answers 504, not 503. Defaults to 29.
    - `response_streaming`: sends the answer to the caller as it comes, from a function, a load balancer or a URL. A function must answer in the streaming format of Lambda. Defaults to false.
    - `request_parameters`: changes to the request before it reaches a `load_balancer`, an `http` or a `service` with `action`, keyed `overwrite:header.<name>`, `overwrite:querystring.<name>` or, with a load balancer, `overwrite:path`. A REST API neither appends to a value nor removes one. A value is one constant, without a single quote, or one value of the request or of the authorizer, such as `$context.authorizer.claims.sub`, without `$${}`. Only `overwrite:path` joins text with `$request.path`, the path of the caller, and `$request.path.<name>`, a parameter of the route, as in `/v1$request.path`. Not on the `Host` header with `load_balancer.server_name`, which writes it. `$request.header.<name>` finds the header whatever the case of its name.
    - `response_parameters`: not taken by a REST API, which does not rewrite the answer of a destination. Declared so that Terraform does not drop it in silence.
  EOT
  type = map(object({
    lambda = optional(object({
      arn                    = string
      permission             = optional(bool, true)
      payload_format_version = optional(string)
      timeout                = optional(number)
    }))
    load_balancer = optional(object({
      listener_arn   = string
      port           = optional(number, 443)
      server_name    = optional(string)
      security_group = optional(object({ id = string }))
    }))
    service_discovery = optional(object({ arn = string }))
    http              = optional(object({ url = string }))
    service = optional(object({
      subtype       = optional(string)
      parameters    = optional(map(string), {})
      action        = optional(string)
      method        = optional(string, "POST")
      template      = optional(string)
      content_types = optional(list(string), ["application/json"])
      role_arn      = string
    }))
    mock = optional(object({
      status_code = optional(number, 200)
      headers     = optional(map(string), {})
      body        = optional(string, "")
    }))
    timeout_in_seconds  = optional(number, 29)
    response_streaming  = optional(bool, false)
    request_parameters  = optional(map(string), {})
    response_parameters = optional(map(map(string)), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for key in keys(var.integrations) : can(regex("^[0-9A-Za-z_-]+$", key))])
    error_message = "integrations must have only keys with letters, digits, hyphens and underscores."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : length([
        for destination in [integration.lambda, integration.load_balancer, integration.service_discovery, integration.http, integration.service, integration.mock] : true if destination != null
      ]) == 1
    ])
    error_message = "integrations[*] must have exactly one destination: lambda, load_balancer, http, service or mock."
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
    condition = var.vpc_link != null || var.vpc_link_id != null ? true : alltrue([
      for integration in var.integrations : integration.load_balancer == null
    ])
    error_message = "integrations[*].load_balancer is in the private network: set vpc_link, to create a link to it, or vpc_link_id, to use one that exists."
  }

  # Over HTTP, the requests would cross the internet in clear.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.http == null ? true : can(regex("^https://\\S+$", integration.http.url))
    ])
    error_message = "integrations[*].http.url must be a URL that starts with \"https://\"."
  }

  # A wait above 29 seconds takes a higher quota of AWS, which the module cannot know of.
  validation {
    condition = alltrue([
      for integration in var.integrations :
      integration.timeout_in_seconds >= 0.05 && integration.timeout_in_seconds <= (integration.response_streaming ? 900 : 300) && tonumber(format("%.3f", integration.timeout_in_seconds)) == integration.timeout_in_seconds
    ])
    error_message = "integrations[*].timeout_in_seconds must be from 0.05 to 300, or to 900 with response_streaming, with at most 3 decimal places."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : !integration.response_streaming || integration.lambda != null || integration.load_balancer != null || integration.http != null
    ])
    error_message = "integrations[*].response_streaming is only of lambda, load_balancer and http: a service and a fixed answer come whole."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.mock == null ? true : integration.mock.status_code >= 200 && integration.mock.status_code <= 599 && floor(integration.mock.status_code) == integration.mock.status_code
    ])
    error_message = "integrations[*].mock.status_code must be a status code from 200 to 599."
  }

  # The statement_id of the permission takes 100 characters, and the module adds 24 of its own.
  validation {
    condition = alltrue([
      for key, integration in var.integrations : integration.lambda == null ? true : length("${var.name}${key}") <= 76
    ])
    error_message = "integrations keys of a function must have at most 76 characters minus the ones of name, so that the statement_id of its permission fits in 100."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : (integration.service.subtype == null) != (integration.service.action == null)
    ])
    error_message = "integrations[*].service must have exactly one of subtype, for an action of the api-gateway module, with parameters, and action, for any other, with a template."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : integration.service.subtype == null ? true : integration.service.template == null && integration.service.method == "POST"
    ])
    error_message = "integrations[*].service.template and integrations[*].service.method are only of action: a subtype writes its own request."
  }

  # The integration is created, and only the deployment of the API refuses it, as "AWS Service of type appconfig not
  # supported".
  validation {
    condition     = alltrue([for integration in var.integrations : integration.service == null ? true : integration.service.subtype != "AppConfig-GetConfiguration"])
    error_message = "integrations[*].service.subtype must not be \"AppConfig-GetConfiguration\": a REST API does not call AppConfig. Read the configuration in a function, and take it as a lambda integration."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : integration.service.subtype == null ? true : integration.service.subtype == "AppConfig-GetConfiguration" ? true : can(local.service_parameters[integration.service.subtype])
    ])
    error_message = "integrations[*].service.subtype must be one of: ${join(", ", keys(local.service_parameters))}."
  }

  # A subtype that is not one of them is left to the validations above.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : alltrue([
        for name in keys(integration.service.parameters) : contains(
          integration.service.subtype == null ? ["Region"] : try(concat(local.service_parameters[integration.service.subtype], lookup(local.optional_parameters, integration.service.subtype, []), ["Region"]), [name]),
          name,
        )
      ])
    ])
    error_message = "integrations[*].service.parameters must have only the parameters that the subtype takes, besides Region, which is the only one with action. Unknown: ${join("; ", flatten([
      for key, integration in var.integrations : [
        for name in keys(integration.service.parameters) : "${name} of ${key}${try(", which takes ${join(", ", concat(local.service_parameters[integration.service.subtype], lookup(local.optional_parameters, integration.service.subtype, []), ["Region"]))}", "")}"
        if !contains(try(concat(local.service_parameters[integration.service.subtype], lookup(local.optional_parameters, integration.service.subtype, []), ["Region"]), ["Region"]), name)
      ] if integration.service != null
    ]))}."
  }

  # Only the names are read, so that a value known at the apply does not defer the check.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : alltrue([
        for name in try(local.service_parameters[integration.service.subtype], []) : contains(keys(integration.service.parameters), name)
      ])
    ])
    error_message = "integrations[*].service.parameters must have every parameter that its subtype requires. Missing: ${join(", ", flatten([
      for key, integration in var.integrations : [
        for name in try(local.service_parameters[integration.service.subtype], []) : "${name} of ${key}"
        if !contains(keys(integration.service.parameters), name)
      ] if integration.service != null
    ]))}."
  }

  # A null comes from an output with no value, and would reach AWS as a parameter that is not there.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : alltrue([
        for name, value in integration.service.parameters : value != null
        if contains(try(local.service_parameters[integration.service.subtype], []), name)
      ])
    ])
    error_message = "integrations[*].service.parameters must give a value, not null, to every parameter that its subtype requires."
  }

  # A value written wrong would be sent as text, or read as nothing.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : alltrue([
        for value in values(integration.service.parameters) : value == null ? true : can(regex("^\\$(${local.template_value})$", value)) || (
          !can(regex("^\\$!?[A-Za-z_]", value)) && !can(regex("\\$(request|context|stageVariables)\\.|\\$\\{", replace(value, "/\\$\\{(${local.template_value})\\}/", "")))
        )
      ])
    ])
    error_message = "integrations[*].service.parameters must write a value of the request as \"$request.body\", \"$request.body.<field>\", \"$request.header.<name>\", \"$request.querystring.<name>\", \"$request.path.<name>\", \"$context.<name>\" or \"$stageVariables.<name>\", and, in the middle of a text, between braces, such as \"order-$${request.path.id}\". A name of $context has only letters, digits, _ and -, but the one of a claim, such as \"$context.authorizer.claims.cognito:username\"."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : alltrue([
        for name, value in integration.service.parameters :
        value == null ? true : name == "QueueUrl" ? can(regex("^https://[^/$]+/[^/$]+/[^/$]+$", value)) : name != "Region" ? true : can(regex("^[a-z0-9-]+$", value))
      ])
    ])
    error_message = "integrations[*].service.parameters.QueueUrl must be the URL of the queue, such as the output url of the sqs-queue module, and integrations[*].service.parameters.Region a region, such as \"us-east-1\": both are constants, because they make the address of the request."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : alltrue([
        for name, value in integration.service.parameters : value == null ? true : !contains(local.number_parameters, name) ? true : (
          can(regex("^-?(0|[1-9][0-9]*)(\\.[0-9]+)?$", value)) || can(regex(local.one_template_value, value))
        )
      ])
    ])
    error_message = "integrations[*].service.parameters of a number, ${join(", ", local.number_parameters)}, must be one number, such as \"10\", or one value of the request, such as \"$request.querystring.delay\"."
  }

  # The template writes as JSON only the body and a claim. Any other value goes as text, which the service refuses.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : alltrue([
        for name, value in integration.service.parameters : value == null ? true : !contains(local.json_parameters, name) ? true : (
          can(regex(local.json_value, value)) ||
          can(jsondecode(replace(value, "/\\$\\{[^}]*\\}/", "x")))
        )
      ])
    ])
    error_message = "integrations[*].service.parameters of JSON, ${join(", ", local.json_parameters)}, must be JSON, as jsonencode() writes it, with $${...} only inside its texts, or \"$request.body\", \"$request.body.<field>\" or, on routes of a jwt authorizer, a claim, such as \"$context.authorizer.claims.roles\". Any other value of the request would reach the service as text."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : alltrue([
        for name, value in integration.service.parameters : value == null ? true : name != "Data" ? true : (
          value != "" && (can(regex(local.one_template_value, value)) || !strcontains(value, "$${")) && !can(regex("context\\.authorizer\\.claims\\.", value))
        )
      ])
    ])
    error_message = "integrations[*].service.parameters.Data must be one value, not empty, a constant or one of the request, such as \"$request.body\", and not a claim of the token, which a jwt authorizer gives between quotes."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/.+$", integration.service.role_arn))
    ])
    error_message = "integrations[*].service.role_arn must be the ARN of an IAM role, such as \"arn:aws:iam::123456789012:role/api\"."
  }

  # A binary body reaches a template in base64. An action without a template has none.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.service == null ? true : (
        integration.service.template == null && integration.service.subtype == null
        ) ? true : !anytrue(flatten([
          for type in integration.service.content_types : [
            for binary in var.binary_media_types : contains([lower(type), "${split("/", lower(type))[0]}/*", "*/*"], lower(binary))
          ]
      ]))
    ])
    error_message = "integrations[*].service with a template takes none of the types of binary_media_types, whose bodies would reach it in base64: take the type out of binary_media_types or of service.content_types. \"*/*\" covers every type, so name the binary ones, such as \"image/png\"."
  }

  validation {
    condition     = alltrue([for integration in var.integrations : integration.service_discovery == null])
    error_message = "integrations[*].service_discovery is not taken by a REST API: put a load balancer in front, or use the api-gateway module."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : integration.lambda == null ? true : coalesce(integration.lambda.payload_format_version, "1.0") == "1.0"
    ])
    error_message = "integrations[*].lambda.payload_format_version must be \"1.0\" or left out: a REST API sends a function only the event of format 1.0. Write the function for it, or use the api-gateway module."
  }

  validation {
    condition     = alltrue([for integration in var.integrations : length(integration.response_parameters) == 0])
    error_message = "integrations[*].response_parameters is not taken by a REST API, which does not rewrite the answer of a proxy: have the function or the server answer as wanted, or use the api-gateway module."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : alltrue([
        for name in keys(integration.request_parameters) :
        can(regex("^overwrite:(header|querystring)\\.\\S+$", name)) || (name == "overwrite:path" && integration.load_balancer != null)
      ])
    ])
    error_message = "integrations[*].request_parameters must have only keys \"overwrite:header.<name>\", \"overwrite:querystring.<name>\" and, with load_balancer, \"overwrite:path\". A REST API neither appends to a value nor removes one: overwrite it, or have the destination do it."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : length(integration.request_parameters) == 0 ? true : (
        integration.lambda == null && integration.mock == null && try(integration.service.subtype == null, true)
      )
    ])
    error_message = "integrations[*].request_parameters is only of load_balancer, http and service.action: a function and a fixed answer take the request as it comes, and what a subtype receives is written in service.parameters."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : alltrue([
        for name, value in integration.request_parameters : name == "overwrite:path" ? true : value != null && (
          can(regex("^\\$(${local.request_value}|context\\.[^\\s'{}$]+|stageVariables\\.[0-9A-Za-z_]+)$", value)) ||
          !can(regex("^\\$!?[A-Za-z_]|\\$(request|context|stageVariables)\\.|\\$\\{", value))
        )
      ])
    ])
    error_message = "integrations[*].request_parameters must give each name one value: a constant, or a value of the request or of the authorizer, such as \"$request.header.x-id\", \"$context.authorizer.claims.sub\" or \"$stageVariables.colour\". Only overwrite:path joins a text and a value."
  }

  # The API writes a constant between single quotes.
  validation {
    condition = alltrue([
      for integration in var.integrations : alltrue([
        for name, value in integration.request_parameters : name == "overwrite:path" || value == null ? true : !strcontains(value, "'")
      ])
    ])
    error_message = "integrations[*].request_parameters must have no single quote in a constant, which a REST API writes between them."
  }

  validation {
    condition = alltrue([
      for integration in var.integrations : alltrue([
        for name, value in integration.request_parameters : name != "overwrite:path" ? true : value != null && !can(regex(
          "^\\$!?[A-Za-z_]|\\$(request|context|stageVariables)\\.|\\$\\{",
          replace(value, "/\\$\\{request\\.path(\\.[0-9A-Za-z._-]+)?\\}|\\$request\\.path(\\.[0-9A-Za-z._-]+|\\b)/", ""),
        ))
      ])
    ])
    error_message = "integrations[*].request_parameters[\"overwrite:path\"] takes only text, $request.path and $request.path.<name>, such as \"/v1/$request.path.proxy\"."
  }

  # The name is the host of the address, and one would silently take the place of the other. Header names are not case
  # sensitive.
  validation {
    condition = alltrue([
      for integration in var.integrations : integration.load_balancer == null ? true : integration.load_balancer.server_name == null ? true : !anytrue([
        for name in keys(integration.request_parameters) : lower(name) == "overwrite:header.host"
      ])
    ])
    error_message = "integrations[*].request_parameters must not write the Host header with load_balancer.server_name, which writes it: drop \"overwrite:header.Host\" and the like."
  }

  # The two would be the same stage variable, which names the function of each integration.
  validation {
    condition     = length(distinct([for key in keys(var.integrations) : replace(key, "-", "_")])) == length(var.integrations)
    error_message = "integrations must have no two keys that differ only by a hyphen and an underscore."
  }
}

variable "routes" {
  description = <<-EOT
    Routes of the API, by `METHOD /path`, such as `GET /orders/{id}`, or `$default`, which takes every request that no other route takes, with any method. `$default` takes neither `throttling` nor `cache`. Declare them here or in `contract`, and in only one of the two. The methods are ANY, DELETE, GET, HEAD, OPTIONS, PATCH, POST and PUT. A path may have parameters, such as `{id}`, and end with a greedy one, such as `{proxy+}`. A REST API takes one variable at each point of the paths: `/orders/{id}` goes with `/orders/{id}/items`, not with `/orders/{order}/items`. With a `domain` without `path`, `/ping` and `/sping` are refused, because AWS answers them itself.

    What a caller meets:

    - With the `X-HTTP-Method-Override` header, the API treats the request with the method that it names: whatever filters methods in front of the API must account for it.
    - In the query string, `|`, `{` and `}` must come encoded, and `;` cuts the value.
    - A body takes up to 10 MB, and the headers up to 20,480 bytes, or 8,000 on a private API.
    - An API takes up to 300 paths, a quota that AWS raises on request.

    The attributes of each route:

    - `integration`: key of the destination in `integrations`.
    - `authorization`: who may call the route, which every route says: `public`, anyone; `iam`, only signed requests of an AWS identity; or the key of an authorizer in `authorizers`.
    - `scopes`: scopes of which the token must have at least one, on a route of a `jwt` or `cognito` authorizer.
    - `api_key_required`: whether the route also asks for the key of a client of `usage_plans`. Defaults to false.
    - `throttling`: limit of the route, instead of the one of `throttling`, with both numbers: `rate_limit`, requests a second, and `burst_limit`, the burst above it.
    - `cache`: keeps the answers of the route in the cache of `cache`. Only on a `GET` route, because the cache does not look at the body, and not with `response_streaming`.
      - `ttl_in_seconds`: how long an answer is kept, from 1 to 3600. Defaults to 300.
      - `key_parameters`: what else, besides the path, tells one answer from another, each one `$request.header.<name>`, `$request.querystring.<name>` or `$request.path.<name>`, such as `["$request.querystring.page"]`, or `[]` for nothing else. A request that differs only in what is not named here gets the kept answer.
      - `shared`: whether the same answer goes to everyone who may call the route. When false, a route that is not public also keeps the answers by who asks: by the token of a `jwt` or `cognito` authorizer, or by the values of the request in `identity_sources` of a `lambda` one. Only true is taken by an `iam` route, and by one whose `lambda` authorizer reads in `identity_sources` anything but `$request.` values, or nothing: the cache keeps answers by those only. Defaults to false.
  EOT
  type = map(object({
    integration      = string
    authorization    = string
    scopes           = optional(list(string), [])
    api_key_required = optional(bool, false)
    throttling = optional(object({
      rate_limit  = number
      burst_limit = number
    }))
    cache = optional(object({
      ttl_in_seconds = optional(number, 300)
      key_parameters = list(string)
      shared         = optional(bool, false)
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
        concat(["public", "iam"], [for key, authorizer in var.authorizers : key if authorizer.jwt == null && authorizer.cognito == null]),
        route.authorization,
      )
    ])
    error_message = "routes[*].scopes is only of a route whose authorization is a jwt or cognito authorizer."
  }

  # With a limit of 0, the API answers 429 to every request.
  validation {
    condition = alltrue([
      for route in var.routes : route.throttling == null ? true : try(route.throttling.rate_limit > 0 && route.throttling.burst_limit > 0, false)
    ])
    error_message = "routes[*].throttling.rate_limit and routes[*].throttling.burst_limit must be greater than 0."
  }

  # Each path cut at its variables: at one point, a single name.
  validation {
    condition = alltrue([
      for paths in [[for key in keys(var.routes) : split("/", try(split(" ", key)[1], ""))]] :
      length(distinct(flatten([for path in paths : [for index, segment in path : jsonencode([slice(path, 0, index), segment]) if startswith(segment, "{")]]))) ==
      length(distinct(flatten([for path in paths : [for index, segment in path : jsonencode(slice(path, 0, index)) if startswith(segment, "{")]])))
    ])
    error_message = "routes must give a single variable to each point of the paths, because a REST API takes one: write /orders/{id} and /orders/{id}/items, and not /orders/{order}/items."
  }

  validation {
    condition = var.domain == null ? true : var.domain.path != "" ? true : alltrue([
      for key in keys(var.routes) : !contains(["/ping", "/sping"], try(split(" ", key)[1], ""))
    ])
    error_message = "routes must have neither /ping nor /sping with a domain that has no path: AWS answers them itself. Use another path, such as /health, or give domain.path."
  }

  # The limit of $default is the one of the whole API, and its answers would be kept for every path.
  validation {
    condition     = alltrue([for key, route in var.routes : route.throttling == null && route.cache == null if key == "$default"])
    error_message = "routes[\"$default\"] takes neither throttling nor cache: use throttling of the module, or declare the route."
  }

  # The signature changes in every request, so no answer would be found by it.
  validation {
    condition     = alltrue([for route in var.routes : route.cache == null ? true : route.authorization != "iam" || route.cache.shared])
    error_message = "routes[*].cache of a route with authorization \"iam\" needs shared = true: the same answer goes to everyone who may call it."
  }

  validation {
    condition = alltrue([
      for route in var.routes : route.cache == null ? true : (
        route.cache.ttl_in_seconds >= 1 && route.cache.ttl_in_seconds <= 3600 && floor(route.cache.ttl_in_seconds) == route.cache.ttl_in_seconds
      )
    ])
    error_message = "routes[*].cache.ttl_in_seconds must be a whole number from 1 to 3600."
  }

  # The key of the cache does not see the body.
  validation {
    condition     = alltrue([for key, route in var.routes : route.cache == null ? true : key == "$default" || startswith(key, "GET ")])
    error_message = "routes[*].cache is only of a GET route: the cache does not look at the body, so it would answer another request with the answer to this one."
  }

  validation {
    condition = alltrue([
      for route in var.routes : route.cache == null ? true : !try(var.integrations[route.integration].response_streaming, false)
    ])
    error_message = "routes[*].cache is not taken on a route whose integration has response_streaming: the API keeps no answer that goes out in parts."
  }

  validation {
    condition = alltrue([
      for route in var.routes : route.cache == null ? true : try(alltrue([for source in route.cache.key_parameters : can(regex("^\\$request\\.(header|querystring|path)\\.[^\\s'{}$]+$", source))]), false)
    ])
    error_message = "routes[*].cache.key_parameters must each be \"$request.header.<name>\", \"$request.querystring.<name>\" or \"$request.path.<name>\": the cache keeps answers by no other value."
  }

  # Only a value of the request tells one caller from another in the key of the cache.
  validation {
    condition = alltrue([
      for route in var.routes : route.cache == null ? true : route.cache.shared ? true : try(var.authorizers[route.authorization].lambda, null) == null ? true : (
        length(var.authorizers[route.authorization].lambda.identity_sources) > 0 && alltrue([for source in var.authorizers[route.authorization].lambda.identity_sources : startswith(source, "$request.")])
      )
    ])
    error_message = "routes[*].cache of a route whose lambda authorizer has no source in identity_sources, or one that is no value of the request, such as \"$context.identity.sourceIp\", needs shared = true: the cache keeps answers by the \"$request.\" ones only, and would give the answer of one caller to another."
  }

  # A claim goes into the request as it comes, and only a jwt authorizer gives it as JSON.
  validation {
    condition = alltrue([
      for route in var.routes : try(var.authorizers[route.authorization].jwt != null, false) ? true : !anytrue([
        for name, value in try(var.integrations[route.integration].service.parameters, {}) :
        contains(local.json_parameters, name) && can(regex("^\\$\\{?${local.claim_value}\\}?$", value))
      ])
    ])
    error_message = "routes[*].authorization must be a jwt authorizer on a route of a service that reads a parameter of JSON from a claim, such as Resources = \"$context.authorizer.claims.roles\": only jwt gives a claim as JSON. Or write the JSON around it, as in jsonencode([\"$${context.authorizer.claims.roles}\"])."
  }
}

variable "contract" {
  description = <<-EOT
    OpenAPI document whose operations become routes, in place of `routes`. Without annotations of API Gateway and without `validation`, only the routes of the document are read, from OpenAPI 3.0 or 3.1. With one of the two, the whole document is imported, and it must be 3.0.

    Each operation says who may call it, in its `security` or in the one at the root of the document: `[]` for anyone, or a list of requirements whose scheme is named `iam`, as a key of `authorizers`, or is described to AWS by the document itself, with one authorizer at most. A scheme named `api_key`, or of the header `x-api-key`, asks for the key of a client besides. Scopes go only to a `jwt` or `cognito` authorizer.

    A body is only checked, and only with `validation`, in a request whose `Content-Type` the operation declares. With any other, the API calls the destination with the body unchecked, so a function must check the type before it trusts the body.

    - `openapi`: text of the document, in JSON or YAML. The module follows no `$ref` of a path or of an operation, so bundle the document into one file. When the whole document is imported, AWS takes a name of a model with only letters and digits, no `$ref` to another file, a variable of a path only as a whole segment, such as `/files/{id}` and not `/files/{id}.json`, a file of up to 6 MB and models of up to 400 KB each.
    - `integration`: key of `integrations` that the operations call. An operation with an `x-amazon-apigateway-integration` of its own keeps it.
    - `validation`: has the API check each request against the document before it reaches the destination: `all`, `body` or `parameters`. Of a parameter, it only checks that it came, not its type, its format or its `enum`. A body is checked as JSON Schema draft 4: AWS takes no `nullable`, `discriminator`, `readOnly`, `exclusiveMinimum`, `example` or `default`, and leaves `minItems` and `maxItems` out of the check.
    - `fail_on_warnings`: whether a warning of the import stops the `apply`. Defaults to true.
    - `operations`: what differs for some of the operations, each named by its `operationId` or by `METHOD /path`, with `ANY` for `x-amazon-apigateway-any-method`. On a path whose `ANY` has a `throttling`, name by `METHOD /path` each operation that has a `throttling` or a `cache`.
      - `integration`: key of the destination of the operation, instead of `integration`. Not on an operation with an integration of its own.
      - `api_key_required`: whether the operation also asks for the key of a client. Defaults to false.
      - `throttling`: limit of its route, as `throttling` of `routes`.
      - `cache`: keeps the answers of its route, as `cache` of `routes`. An operation with an integration of its own takes only `shared = true` and `key_parameters = []`, because its answers are kept by the `cacheKeyParameters` of the annotation. Only `shared = true` serves one of `iam`, and one whose callers the cache cannot tell apart: of a scheme that the document describes, of `x-amazon-apigateway-auth` or of a `lambda` authorizer as the ones that `routes` says.
  EOT
  type = object({
    openapi          = string
    integration      = optional(string)
    validation       = optional(string)
    fail_on_warnings = optional(bool, true)
    operations = optional(map(object({
      integration      = optional(string)
      api_key_required = optional(bool, false)
      throttling = optional(object({
        rate_limit  = number
        burst_limit = number
      }))
      cache = optional(object({
        ttl_in_seconds = optional(number, 300)
        key_parameters = list(string)
        shared         = optional(bool, false)
      }))
    })), {})
  })
  default = null

  # A condition cannot read a local made from its own variable, so each one reads the document again, as
  # local.document does.
  validation {
    condition     = var.contract == null ? true : can(regex("^3(\\.|$)", try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi)).openapi))
    error_message = "contract.openapi must be an OpenAPI 3 document, in JSON or YAML, such as one that starts with \"openapi: 3.0.1\"."
  }

  validation {
    condition     = var.contract == null ? true : var.contract.validation == null ? true : contains(["all", "body", "parameters"], var.contract.validation)
    error_message = "contract.validation must be \"all\", \"body\" or \"parameters\", or left out to check no request."
  }

  # A text that cannot be read is left to the validation above.
  validation {
    condition = var.contract == null ? true : alltrue([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] :
      document == null ? true : anytrue(flatten([
        for path, item in try(merge(document.paths, {}), {}) : [
          for method in try(keys(item), []) : contains(keys(local.method_names), method)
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
          [for method, operation in try(merge(item, {}), {}) : can(keys(operation)) if contains(keys(local.method_names), method)],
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
          field != "$ref" && (contains(keys(local.method_names), field) ? !can(value["$ref"]) : true)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must write each path and each operation in the document itself: the module follows no $ref, so what the other one declares, such as its security, would be lost. Bundle the document into one file first."
  }

  # AWS takes no 3.1 document. When only the routes are read, the version does not reach it.
  validation {
    condition = var.contract == null ? true : (
      var.contract.validation == null && !try(strcontains(var.contract.openapi, "x-amazon-apigateway-"), false) ? true :
      can(regex("^3\\.0(\\.|$)", try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi)).openapi))
    )
    error_message = "contract.openapi must be OpenAPI 3.0 when it is validated or carries annotations of AWS, which takes no 3.1 document. Many libraries, such as FastAPI, write 3.1 by default: ask them for 3.0."
  }

  # Every operation says who may call it: with nothing, it would be open. The extension of AWS also says it.
  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : try(operation["x-amazon-apigateway-auth"].type, null) != null || try(operation.security, document.security, null) != null
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must declare the security of every operation, on it or at the root of the document: a scheme named iam, as a key of authorizers or described to AWS by the document itself. To leave a route public on purpose, write security: [] on its operation."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for security in [try(operation.security, document.security, null)] :
            security == null ? true : jsonencode(security) == "[]" ? true : try(length(security) > 0 && alltrue([for requirement in security : length(keys(requirement)) > 0]), false)
          ]
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must have in the security of each operation [] or a list of requirements, each one with its scheme, such as [{ iam: [] }]."
  }

  # A scheme that nobody describes would let anyone in.
  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for requirement in try(concat(operation.security, []), concat(document.security, []), []) : [
              for scheme in try(keys(requirement), []) : anytrue([
                contains(concat(["iam", "api_key"], keys(var.authorizers)), scheme),
                can(document.components.securitySchemes[scheme]["x-amazon-apigateway-authtype"]),
                can(document.components.securitySchemes[scheme]["x-amazon-apigateway-authorizer"]),
                try(document.components.securitySchemes[scheme].type == "apiKey" && lower(document.components.securitySchemes[scheme].name) == "x-api-key", false),
              ])
            ]
          ]
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must name in security only iam, a key of authorizers, api_key or a scheme that the document itself describes to AWS."
  }

  # A REST API takes one authorizer on a method.
  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : length(distinct([
            for scheme in flatten([for requirement in try(concat(operation.security, []), concat(document.security, []), []) : keys(requirement)]) : scheme
            # What is left is the key of a client.
            if contains(concat(["iam"], keys(var.authorizers)), scheme) || can(document.components.securitySchemes[scheme]["x-amazon-apigateway-authorizer"]) || can(document.components.securitySchemes[scheme]["x-amazon-apigateway-authtype"])
          ])) <= 1 if contains(["delete", "get", "head", "options", "patch", "post", "put", "x-amazon-apigateway-any-method"], method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must name one authorizer at most in the security of each operation: a REST API takes one."
  }

  # The module writes its own scheme under this name, in the place of the one of the document.
  validation {
    condition = var.contract == null ? true : alltrue([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] :
      !can(document.components.securitySchemes.api_key["x-amazon-apigateway-authorizer"]) && !can(document.components.securitySchemes.api_key["x-amazon-apigateway-authtype"])
    ])
    error_message = "contract.openapi must not describe an authorizer as api_key, the name AWS exports the key of a client with: the module writes that scheme, and the authorizer would be lost. Give it another name."
  }

  # What is not read as a text would be dropped, and the route would ask for no scope at all.
  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for requirement in flatten([try(operation.security, document.security, null)]) : [
              for scopes in try(values(requirement), []) : try(alltrue([for scope in concat(scopes, []) : length(tostring(scope)) > 0]), false)
            ]
          ]
          if contains(keys(local.method_names), method)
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
              !contains(concat(["iam"], [for key, authorizer in var.authorizers : key if authorizer.jwt == null && authorizer.cognito == null]), scheme)
              if length(try(compact(flatten([scopes])), [])) > 0
            ]
          ]
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must give scopes only to the scheme of a jwt or cognito authorizer: leave the list of any other one empty, such as iam: []."
  }

  # Each path cut at its variables: at one point, a single name.
  validation {
    condition = var.contract == null ? true : alltrue([
      for paths in [[for path in try(keys(try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi)).paths), []) : split("/", path)]] :
      length(distinct(flatten([for path in paths : [for index, segment in path : jsonencode([slice(path, 0, index), segment]) if startswith(segment, "{")]]))) ==
      length(distinct(flatten([for path in paths : [for index, segment in path : jsonencode(slice(path, 0, index)) if startswith(segment, "{")]])))
    ])
    error_message = "contract.openapi must give a single variable to each point of the paths, because a REST API takes one: write /orders/{id} and /orders/{id}/items, and not /orders/{order}/items."
  }

  validation {
    condition = var.contract == null ? true : var.domain == null ? true : var.domain.path != "" ? true : alltrue([
      for path in try(keys(try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi)).paths), []) : !contains(["/ping", "/sping"], path)
    ])
    error_message = "contract.openapi must have neither /ping nor /sping with a domain that has no path: AWS answers them itself. Use another path, such as /health, or give domain.path."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for name in keys(var.contract.operations) : length(flatten([
          for path, item in try(merge(document.paths, {}), {}) : [
            for method, operation in try(merge(item, {}), {}) : method
            if contains(keys(local.method_names), method) && (name == "${lookup(local.method_names, method, upper(method))} ${path}" || name == try(operation.operationId, null))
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
          for method, operation in try(merge(item, {}), {}) : !(contains(keys(var.contract.operations), "${lookup(local.method_names, method, upper(method))} ${path}") && contains(keys(var.contract.operations), try(operation.operationId, "")))
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.operations must name each operation once, by its operationId or by its \"METHOD /path\", and not by both."
  }

  # The settings of the stage name a method, and the keys of what differs come from the call alone.
  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for limited in [try(var.contract.operations[item["x-amazon-apigateway-any-method"].operationId].throttling, var.contract.operations["ANY ${path}"].throttling, null) != null] : [
            for method, operation in try(merge(item, {}), {}) :
            !(limited && (try(var.contract.operations[operation.operationId].throttling, null) != null || try(var.contract.operations[operation.operationId].cache, null) != null))
            if contains(keys(local.method_names), method)
          ]
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.operations must name by \"METHOD /path\", and not by operationId, each operation with a throttling or a cache on a path where ANY has a throttling, ANY included: a stage takes no ANY, so the module opens that limit in each method."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for own in [try(var.contract.operations[operation.operationId].integration, var.contract.operations["${local.method_names[method]} ${path}"].integration, null)] :
            can(operation["x-amazon-apigateway-integration"]) || try(var.integrations[own == null ? var.contract.integration : own], null) != null
          ]
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.integration, or contract.operations[*].integration for an operation with its own, must name the destination of every operation without an x-amazon-apigateway-integration, by its key in integrations."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for own in [try(var.contract.operations[operation.operationId].integration, var.contract.operations["${local.method_names[method]} ${path}"].integration, null)] :
            own == null || !can(operation["x-amazon-apigateway-integration"])
          ]
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.operations[*].integration is not taken on an operation with an x-amazon-apigateway-integration of its own, which keeps it: take one of the two out."
  }

  # With a limit of 0, the API answers 429 to every request.
  validation {
    condition = var.contract == null ? true : alltrue([
      for operation in var.contract.operations : operation.throttling == null ? true : try(operation.throttling.rate_limit > 0 && operation.throttling.burst_limit > 0, false)
    ])
    error_message = "contract.operations[*].throttling.rate_limit and contract.operations[*].throttling.burst_limit must be greater than 0."
  }

  validation {
    condition = var.contract == null ? true : alltrue([
      for operation in var.contract.operations : operation.cache == null ? true : (
        operation.cache.ttl_in_seconds >= 1 && operation.cache.ttl_in_seconds <= 3600 && floor(operation.cache.ttl_in_seconds) == operation.cache.ttl_in_seconds
      )
    ])
    error_message = "contract.operations[*].cache.ttl_in_seconds must be a whole number from 1 to 3600."
  }

  validation {
    condition = var.contract == null ? true : alltrue([
      for operation in var.contract.operations : operation.cache == null ? true : try(alltrue([for source in operation.cache.key_parameters : can(regex("^\\$request\\.(header|querystring|path)\\.[^\\s'{}$]+$", source))]), false)
    ])
    error_message = "contract.operations[*].cache.key_parameters must each be \"$request.header.<name>\", \"$request.querystring.<name>\" or \"$request.path.<name>\": the cache keeps answers by no other value."
  }

  # The key of the cache does not see the body.
  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for cache in [try(var.contract.operations[operation.operationId].cache, var.contract.operations["${local.method_names[method]} ${path}"].cache, null)] :
            cache == null ? true : method == "get"
          ]
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.operations[*].cache is only of a GET operation: the cache does not look at the body, so it would answer another request with the answer to this one."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for own in [try(var.contract.operations[operation.operationId].integration, var.contract.operations["${local.method_names[method]} ${path}"].integration, null)] :
            [
              for cache in [try(var.contract.operations[operation.operationId].cache, var.contract.operations["${local.method_names[method]} ${path}"].cache, null)] :
              cache == null ? true : can(operation["x-amazon-apigateway-integration"]) ? true : !try(var.integrations[own == null ? var.contract.integration : own].response_streaming, false)
            ]
          ]
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.operations[*].cache is not taken on an operation whose integration has response_streaming: the API keeps no answer that goes out in parts."
  }

  # The signature changes in every request, so no answer would be found by it.
  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for cache in [try(var.contract.operations[operation.operationId].cache, var.contract.operations["${local.method_names[method]} ${path}"].cache, null)] :
            cache == null ? true : cache.shared || !contains(flatten([for requirement in try(concat(operation.security, []), concat(document.security, []), []) : try(keys(requirement), [])]), "iam")
          ]
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.operations[*].cache of an operation of iam needs shared = true: the same answer goes to everyone who may call it."
  }

  # Only a value of the request tells one caller from another in the key of the cache.
  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for cache in [try(var.contract.operations[operation.operationId].cache, var.contract.operations["${local.method_names[method]} ${path}"].cache, null)] :
            cache == null ? true : cache.shared ? true : try(operation["x-amazon-apigateway-auth"].type, "NONE") == "NONE" && alltrue([
              for scheme in flatten([for requirement in try(concat(operation.security, []), concat(document.security, []), []) : try(keys(requirement), [])]) :
              try(var.authorizers[scheme].lambda == null ? true : length(var.authorizers[scheme].lambda.identity_sources) > 0 && alltrue([for source in var.authorizers[scheme].lambda.identity_sources : startswith(source, "$request.")]), false)
              # What is left is the key of a client, or iam, which has a rule of its own.
              if contains(keys(var.authorizers), scheme) || can(document.components.securitySchemes[scheme]["x-amazon-apigateway-authorizer"]) || can(document.components.securitySchemes[scheme]["x-amazon-apigateway-authtype"])
            ])
          ]
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.operations[*].cache needs shared = true on an operation whose callers the cache cannot tell apart: one of a scheme that the document describes, of x-amazon-apigateway-auth or of a lambda authorizer with no source in identity_sources, or one that is no \"$request.\" value of the request."
  }

  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for cache in [try(var.contract.operations[operation.operationId].cache, var.contract.operations["${local.method_names[method]} ${path}"].cache, null)] :
            cache == null ? true : !can(operation["x-amazon-apigateway-integration"]) ? true : cache.shared && try(length(cache.key_parameters) == 0, false)
          ]
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.operations[*].cache of an operation with an x-amazon-apigateway-integration of its own must have shared = true and key_parameters = []: its answers are kept by the cacheKeyParameters of the annotation."
  }

  # A claim goes into the request as it comes, and only a jwt authorizer gives it as JSON.
  validation {
    condition = var.contract == null ? true : alltrue(flatten([
      for document in [try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)] : [
        for path, item in try(merge(document.paths, {}), {}) : [
          for method, operation in try(merge(item, {}), {}) : [
            for own in [try(var.contract.operations[operation.operationId].integration, var.contract.operations["${local.method_names[method]} ${path}"].integration, null)] :
            can(operation["x-amazon-apigateway-integration"]) ? true : anytrue([for scheme in flatten([for requirement in try(concat(operation.security, []), concat(document.security, []), []) : try(keys(requirement), [])]) : try(var.authorizers[scheme].jwt != null, false)]) ? true : !anytrue([
              for name, value in try(var.integrations[own == null ? var.contract.integration : own].service.parameters, {}) :
              contains(local.json_parameters, name) && can(regex("^\\$\\{?${local.claim_value}\\}?$", value))
            ])
          ]
          if contains(keys(local.method_names), method)
        ] if startswith(path, "/")
      ]
    ]))
    error_message = "contract.openapi must ask a jwt authorizer on an operation of a service that reads a parameter of JSON from a claim, such as Resources = \"$context.authorizer.claims.roles\": only jwt gives a claim as JSON. Or write the JSON around it, as in jsonencode([\"$${context.authorizer.claims.roles}\"])."
  }
}

variable "authorizers" {
  description = <<-EOT
    Authorizers of the routes, by name, with letters, digits, hyphens and underscores, other than `public`, `iam` and `api_key`. A route asks one by naming it in `authorization`, or in the `security` of its operation in `contract`. AWS takes 10 authorizers in an API, unless it raises the quota. Each one has exactly one of `jwt`, `lambda` and `cognito`.

    - `jwt`: checks the token of a login (JWT) from an OpenID Connect or OAuth 2.0 provider, with no function. A missing or invalid token gets 401, and one that lacks a scope or a claim that is asked, 403. AWS reads the document of each issuer every time it imports the API, so each issuer must be up, public and with a certificate of a known authority in every `apply` that changes the API. It keeps the keys of an issuer for up to 1 hour.
      - `issuer`: URL of who issues the tokens, with `https://`, without query or fragment. The `iss` of the token must be the whole of it, a final slash included.
      - `audience`: values of which the `aud` of the token, or its `client_id`, must be one, from 1 to 100.
      - `identity_source`: header where the token is, the only place it may come from. Defaults to `$request.header.Authorization`.
      - `algorithms`: signing algorithms taken, of RS256, RS384, RS512, ES256, ES384 and ES512. Defaults to `["RS256", "RS384", "RS512"]`.
      - `claims`: up to 10 claims that the token must have, each with this value, other than `iss`, `aud`, `exp`, `nbf`, `iat`, `scope` and `scp`, which AWS checks by itself. A claim that is a list matches no value.
      - `other_issuers`: up to 9 other issuers that the same route takes, each with its `issuer`, `audience` and `claims`.
    - `lambda`: function of your own that decides, and answers with an IAM policy. The whole `lambda-function` module fits in it. On a private API, or with a `policy` that lets anyone in, a request that the function neither allows nor denies on its route goes through: to refuse it, answer with a Deny.
      - `arn`: ARN of the function or of one of its aliases or versions, not with `:$LATEST`. `name` and the key of the authorizer have at most 76 characters together.
      - `permission`: whether the module lets the API invoke the function as an authorizer. Set to false for a function of another account or region, whose owner writes the permission, with `<execution_arn>/authorizers/*` as `source_arn`. Defaults to true.
      - `type`: `request`, whose function receives the request, or `token`, whose function receives only the token. Defaults to `request`.
      - `identity_sources`: values that the function decides by, each one `$request.header.<name>`, `$request.querystring.<name>`, `$context.<name>` or `$stageVariables.<name>`. A `token` one takes a single header. In a `request` one, a request without one of them gets 401, and the function is not asked, whether it keeps answers or not. Defaults to `["$request.header.Authorization"]`.
      - `cache_ttl_in_seconds`: how long an answer is kept for the same `identity_sources`, up to 3600. Defaults to 0, which asks the function about every request. The kept policy of a `token` one serves every route that asks it, so it must cover all of them. In a `request` one, the module adds the method and the path as called, `$context.path`, to the sources, so a yes to `/orders/1` is not a yes to `/orders/2` nor to another method. Each path is asked about once in the time.
      - `payload_format_version`: format of the event that the function receives. A REST API only sends `1.0`.
      - `simple_responses`: not taken by a REST API, whose authorizer answers with an IAM policy: only `false`.
      - `timeout`: timeout of the function, in seconds, as the `lambda-function` module gives it. The module does not read it, because AWS does not document how long a REST API waits for the function of an authorizer.
    - `cognito`: asks a token of a user pool of Cognito. With `scopes` in the route, the access token; without, the ID token.
      - `user_pool_arns`: ARNs of the user pools, at least one.
  EOT
  type = map(object({
    jwt = optional(object({
      issuer          = string
      audience        = list(string)
      identity_source = optional(string, "$request.header.Authorization")
      algorithms      = optional(list(string), ["RS256", "RS384", "RS512"])
      claims          = optional(map(string), {})
      other_issuers = optional(list(object({
        issuer   = string
        audience = list(string)
        claims   = optional(map(string), {})
      })), [])
    }))
    lambda = optional(object({
      arn                    = string
      permission             = optional(bool, true)
      type                   = optional(string, "request")
      identity_sources       = optional(list(string), ["$request.header.Authorization"])
      cache_ttl_in_seconds   = optional(number, 0)
      payload_format_version = optional(string)
      simple_responses       = optional(bool)
      timeout                = optional(number)
    }))
    cognito = optional(object({
      user_pool_arns = list(string)
    }))
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for key in keys(var.authorizers) : can(regex("^[0-9A-Za-z_-]+$", key))])
    error_message = "authorizers must have only keys with letters, digits, hyphens and underscores."
  }

  validation {
    condition     = length(setintersection(keys(var.authorizers), ["public", "iam", "api_key"])) == 0
    error_message = "authorizers must have no key \"public\" or \"iam\", which routes[*].authorization reserves, nor \"api_key\", the name AWS exports the key of a client with."
  }

  validation {
    condition = alltrue([
      for authorizer in var.authorizers : length([for kind in [authorizer.jwt, authorizer.lambda, authorizer.cognito] : true if kind != null]) == 1
    ])
    error_message = "authorizers[*] must have exactly one of jwt, lambda and cognito."
  }

  # AWS reads the document of the issuer under this URL, and compares it, in whole, with the iss of the token.
  validation {
    condition = alltrue(flatten([
      for authorizer in var.authorizers : [
        for jwt in authorizer.jwt[*] : [for issuer in concat([jwt.issuer], jwt.other_issuers[*].issuer) : can(regex("^https://[^?#\\s]+$", issuer))]
      ]
    ]))
    error_message = "authorizers[*].jwt.issuer and authorizers[*].jwt.other_issuers[*].issuer must be a URL that starts with \"https://\", with no query and no fragment, exactly as the iss of the token."
  }

  # Without one, a token that was issued for anything else would do.
  validation {
    condition = alltrue(flatten([
      for authorizer in var.authorizers : [
        for jwt in authorizer.jwt[*] : [
          for audience in concat([jwt.audience], jwt.other_issuers[*].audience) : try(length(audience) > 0 && length(audience) <= 100, false)
        ]
      ]
    ]))
    error_message = "authorizers[*].jwt.audience must have at least one value, and at most 100, and so must the audience of each of jwt.other_issuers."
  }

  validation {
    condition     = alltrue([for authorizer in var.authorizers : try(length(authorizer.jwt.other_issuers) <= 9, true)])
    error_message = "authorizers[*].jwt.other_issuers must have at most 9 issuers: AWS takes 10 in one authorizer, the one of jwt.issuer included."
  }

  validation {
    condition = alltrue(flatten([
      for authorizer in var.authorizers : [
        for jwt in authorizer.jwt[*] : [for claims in concat([jwt.claims], jwt.other_issuers[*].claims) : length(claims) <= 10]
      ]
    ]))
    error_message = "authorizers[*].jwt.claims and authorizers[*].jwt.other_issuers[*].claims must have at most 10 claims each."
  }

  validation {
    condition = alltrue(flatten([
      for authorizer in var.authorizers : [
        for jwt in authorizer.jwt[*] : [
          for claims in concat([jwt.claims], jwt.other_issuers[*].claims) : [for name in keys(claims) : !contains(["iss", "aud", "exp", "nbf", "iat", "scope", "scp"], name)]
        ]
      ]
    ]))
    error_message = "authorizers[*].jwt.claims and authorizers[*].jwt.other_issuers[*].claims must not name iss, aud, exp, nbf, iat, scope or scp, which AWS checks by itself: the issuer by jwt.issuer, the audience by jwt.audience and the scopes by routes[*].scopes."
  }

  validation {
    condition = alltrue(flatten([
      for authorizer in var.authorizers : [
        for jwt in authorizer.jwt[*] : [for claims in concat([jwt.claims], jwt.other_issuers[*].claims) : [for value in values(claims) : value != null]]
      ]
    ]))
    error_message = "authorizers[*].jwt.claims and authorizers[*].jwt.other_issuers[*].claims must give each claim a value, not null."
  }

  validation {
    condition = alltrue([
      for authorizer in var.authorizers : authorizer.jwt == null ? true : try(length(authorizer.jwt.algorithms) > 0 && alltrue([for algorithm in authorizer.jwt.algorithms : can(regex("^(RS|ES)(256|384|512)$", algorithm))]), false)
    ])
    error_message = "authorizers[*].jwt.algorithms must have at least one of RS256, RS384, RS512, ES256, ES384 and ES512, and no other."
  }

  validation {
    condition = alltrue([
      for authorizer in var.authorizers : authorizer.jwt == null ? true : can(regex("^\\$request\\.header\\.[^\\s'{}$]+$", authorizer.jwt.identity_source))
    ])
    error_message = "authorizers[*].jwt.identity_source must be a header, such as \"$request.header.Authorization\": a jwt authorizer takes the token from nowhere else."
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
      for authorizer in var.authorizers : authorizer.lambda == null ? true : contains(["request", "token"], authorizer.lambda.type)
    ])
    error_message = "authorizers[*].lambda.type must be \"request\", whose function receives the request, or \"token\", whose function receives only the token."
  }

  validation {
    condition = alltrue([
      for authorizer in var.authorizers : authorizer.lambda == null ? true : (
        authorizer.lambda.cache_ttl_in_seconds >= 0 && authorizer.lambda.cache_ttl_in_seconds <= 3600 && floor(authorizer.lambda.cache_ttl_in_seconds) == authorizer.lambda.cache_ttl_in_seconds
      )
    ])
    error_message = "authorizers[*].lambda.cache_ttl_in_seconds must be a whole number from 0, which keeps no answer, to 3600."
  }

  validation {
    condition = alltrue(flatten([
      for authorizer in var.authorizers : [
        for lambda in authorizer.lambda[*] : [for source in lambda.identity_sources : can(regex("^\\$(request\\.(header|querystring)|context|stageVariables)\\.[^\\s'{}$,]+$", source))]
      ]
    ]))
    error_message = "authorizers[*].lambda.identity_sources must each be \"$request.header.<name>\", \"$request.querystring.<name>\", \"$context.<name>\" or \"$stageVariables.<name>\"."
  }

  # The module adds the method and the path to these: without one of the caller, the answer to one would be the answer to all.
  validation {
    condition = alltrue([
      for authorizer in var.authorizers : authorizer.lambda == null ? true : authorizer.lambda.cache_ttl_in_seconds <= 0 ? true : length(setsubtract(authorizer.lambda.identity_sources, ["$context.httpMethod", "$context.path", "$context.resourcePath"])) > 0
    ])
    error_message = "authorizers[*].lambda.identity_sources must name what identifies the caller, such as \"$request.header.Authorization\", with cache_ttl_in_seconds above 0."
  }

  validation {
    condition = alltrue([
      for authorizer in var.authorizers : authorizer.lambda == null ? true : authorizer.lambda.type != "token" ? true : (
        length(authorizer.lambda.identity_sources) == 1 && can(regex("^\\$request\\.header\\.", authorizer.lambda.identity_sources[0]))
      )
    ])
    error_message = "authorizers[*].lambda.identity_sources of a token authorizer must be one header, such as [\"$request.header.Authorization\"]: its function receives that value and nothing else."
  }

  validation {
    condition = alltrue([
      for authorizer in var.authorizers : authorizer.lambda == null ? true : coalesce(authorizer.lambda.payload_format_version, "1.0") == "1.0"
    ])
    error_message = "authorizers[*].lambda.payload_format_version must be \"1.0\" or left out: a REST API sends an authorizer only the event of format 1.0. Write the function for it, or use the api-gateway module."
  }

  validation {
    condition     = alltrue([for authorizer in var.authorizers : authorizer.lambda == null ? true : authorizer.lambda.simple_responses != true])
    error_message = "authorizers[*].lambda.simple_responses must be false or left out: the authorizer of a REST API answers with an IAM policy. Have the function return one, or use the api-gateway module."
  }

  validation {
    condition = alltrue([
      for authorizer in var.authorizers : authorizer.cognito == null ? true : try(length(authorizer.cognito.user_pool_arns) > 0 && alltrue([for arn in authorizer.cognito.user_pool_arns : can(regex("^arn:aws[a-z-]*:cognito-idp:[a-z0-9-]+:[0-9]{12}:userpool/.+$", arn))]), false)
    ])
    error_message = "authorizers[*].cognito.user_pool_arns must have at least one ARN of a user pool, such as \"arn:aws:cognito-idp:us-east-1:123456789012:userpool/us-east-1_Abc123\"."
  }
}

variable "cors" {
  description = <<-EOT
    Lets pages of other origins call the API from a browser (CORS), or null to allow none. The API then answers the preflight `OPTIONS` request of each path, and puts the headers in its own errors, in the answers of a service and in the fixed ones. A function or a server behind a proxy writes its own.

    - `allow_origins`: origins of the pages, such as `https://shop.example.com`, or `*` for any, at least one.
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

  validation {
    condition     = var.cors == null ? true : !var.cors.allow_credentials ? true : var.cors.allow_origins == null ? true : !contains(var.cors.allow_origins, "*")
    error_message = "cors.allow_credentials is refused with the origin \"*\": list in cors.allow_origins the origins of the pages that send credentials."
  }
}

variable "throttling" {
  description = <<-EOT
    Limit of requests of the stage, which every route without its own in `routes` or in `contract` takes. AWS applies it as a target, not as a guarantee, and answers 429 above it.

    - `rate_limit`: requests a second. Defaults to 1000.
    - `burst_limit`: requests of a burst above the rate. Defaults to 500.
  EOT
  type = object({
    rate_limit  = optional(number, 1000)
    burst_limit = optional(number, 500)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.throttling.rate_limit > 0 && var.throttling.burst_limit > 0
    error_message = "throttling.rate_limit and throttling.burst_limit must be greater than 0."
  }
}

variable "usage_plans" {
  description = <<-EOT
    Plans that limit the clients that send their API key in the `x-api-key` header to the routes with `api_key_required`, by the name of the plan. A key identifies and limits its client, but does not authenticate it: whoever has it is taken for the client, so `authorization` of each route still says who may call it. AWS applies the limit and the quota of a plan as targets, not as guarantees.

    The module creates the key of each client in a CloudFormation stack of its own, named `<name>-client-<client>`, so that its value never reaches the state, and links it to the plan. Whoever applies needs permission in CloudFormation. To hand a client its key, read it by the ID in the `client_key_ids` output:

    ```sh
    aws apigateway get-api-key --api-key <id> --include-value --query value --output text
    ```

    A client that moves to another plan keeps its key, and gets 403 for a few seconds. A renamed client, a client of a renamed API and one that takes or leaves `key` get another key. A key that the module creates goes with its client, or with the API, also for the other APIs that take it by ID. AWS puts a key in up to 10 plans, and takes up to 300 plans and 10,000 keys in a region.

    When the role that applies reads API keys only by their tags, AWS may deny CloudFormation the read of a key that it has just deleted, and the stack of the client stays in `DELETE_FAILED` with its key gone. Delete it with `aws cloudformation delete-stack --stack-name <name>-client-<client> --retain-resources Key`.

    - `throttling`: limit of each client of the plan, with `rate_limit`, requests a second, and `burst_limit`, the burst above it.
    - `quota`: requests that each client of the plan may make in a period, with `limit` and `period`: `DAY`, `WEEK` or `MONTH`.
    - `clients`: clients of the plan, by name. A client is in one plan. The name of one whose key the module creates has letters, digits and hyphens, with at most 120 characters minus the ones of `name`.
      - `key`: `{ id = <ID of a key that exists> }`, such as the one of another API, for the client to have one key only. Without it, the module creates one.
      - `enabled`: false suspends the client without deleting its key, of a key that the module creates. Defaults to true.
  EOT
  type = map(object({
    throttling = optional(object({
      rate_limit  = number
      burst_limit = number
    }))
    quota = optional(object({
      limit  = number
      period = string
    }))
    clients = optional(map(object({
      key     = optional(object({ id = string }))
      enabled = optional(bool, true)
    })), {})
  }))
  default  = {}
  nullable = false

  # AWS takes a key in one plan of a stage at a time.
  validation {
    condition     = length(distinct(flatten([for plan in var.usage_plans : keys(plan.clients)]))) == length(flatten([for plan in var.usage_plans : keys(plan.clients)]))
    error_message = "usage_plans[*].clients must have each client in only one plan."
  }

  validation {
    condition = length(var.usage_plans) == 0 ? true : anytrue(concat(
      [for route in var.routes : route.api_key_required],
      var.contract == null ? [] : [for operation in var.contract.operations : operation.api_key_required],
      # A document may ask for the key in the security of an operation.
      [for operation in local.contract_operations : try(anytrue([for requirement in operation.security : anytrue([for scheme in keys(requirement) : contains(local.key_schemes, scheme)])]), false)],
    ))
    error_message = "usage_plans limits only who sends a key: set api_key_required in at least one route."
  }

  validation {
    condition     = alltrue([for plan in var.usage_plans : alltrue([for client in plan.clients : client.key == null || client.enabled])])
    error_message = "usage_plans[*].clients[*].enabled is only of a key that the module creates."
  }

  validation {
    condition     = alltrue([for plan in var.usage_plans : alltrue([for client in plan.clients : client.key != null])]) || can(regex("^[A-Za-z][0-9A-Za-z-]*$", var.name))
    error_message = "name must start with a letter and have only letters, digits and hyphens when the module creates the key of a client."
  }

  # The stack of a key is named <name>-client-<client>, and CloudFormation takes 128 characters.
  validation {
    condition = alltrue(flatten([
      for plan in var.usage_plans : [
        for client, own in plan.clients : own.key != null || (can(regex("^[0-9A-Za-z-]+$", client)) && length("${var.name}${client}") <= 120)
      ]
    ]))
    error_message = "usage_plans[*].clients must name each client whose key the module creates with letters, digits and hyphens, and with at most 120 characters minus the ones of name, because the two name its CloudFormation stack."
  }

  validation {
    condition = alltrue(flatten([
      for plan in var.usage_plans : [for client in plan.clients : client.key == null ? true : client.key.id != null]
    ]))
    error_message = "usage_plans[*].clients[*].key.id must be the ID of a key that exists, such as one of the output client_key_ids of another API. To have the module create the key, leave out the whole key."
  }

  validation {
    condition = alltrue([
      for ids in [compact(flatten([for plan in var.usage_plans : [for client in plan.clients : try(client.key.id, null)]]))] : length(distinct(ids)) == length(ids)
    ])
    error_message = "usage_plans[*].clients[*].key.id must be of one client only: AWS takes a key in one plan of a stage at a time."
  }

  # With a limit of 0, the API answers 429 to every request of the client.
  validation {
    condition = alltrue([
      for plan in var.usage_plans : plan.throttling == null ? true : try(plan.throttling.rate_limit > 0 && plan.throttling.burst_limit > 0, false)
    ])
    error_message = "usage_plans[*].throttling.rate_limit and usage_plans[*].throttling.burst_limit must be greater than 0."
  }

  validation {
    condition     = alltrue([for plan in var.usage_plans : plan.quota == null ? true : try(plan.quota.limit > 0, false)])
    error_message = "usage_plans[*].quota.limit must be greater than 0."
  }

  validation {
    condition     = alltrue([for plan in var.usage_plans : plan.quota == null ? true : try(contains(["DAY", "WEEK", "MONTH"], plan.quota.period), false)])
    error_message = "usage_plans[*].quota.period must be \"DAY\", \"WEEK\" or \"MONTH\"."
  }
}

variable "cache" {
  description = <<-EOT
    Cache of the stage, which keeps, encrypted, the answers of the routes that ask for it in `routes` or in `contract`, or null for none. AWS charges it by the hour, even without requests: the one of 0.5 GB costs about US$ 15 a month in `us-east-1` and US$ 20 in `sa-east-1`, at the prices of December 2026 (https://aws.amazon.com/api-gateway/pricing/). Turning it on, changing its size or turning it off takes AWS 4 to 10 minutes, which the `apply` waits for.

    An answer of more than 1 MB is not kept. A caller who asks to skip the cache, with `Cache-Control: max-age=0`, needs `execute-api:InvalidateCache`, and without it gets the kept answer, with a `Warning` header.

    - `size_in_gb`: size of the cache: 0.5, 1.6, 6.1, 13.5, 28.4, 58.2, 118 or 237. Defaults to 0.5.
  EOT
  type = object({
    size_in_gb = optional(number, 0.5)
  })
  default = null

  validation {
    condition     = var.cache == null ? true : contains([0.5, 1.6, 6.1, 13.5, 28.4, 58.2, 118, 237], var.cache.size_in_gb)
    error_message = "cache.size_in_gb must be 0.5, 1.6, 6.1, 13.5, 28.4, 58.2, 118 or 237."
  }

  validation {
    condition = var.cache != null ? true : alltrue(concat(
      [for route in var.routes : route.cache == null],
      var.contract == null ? [] : [for operation in var.contract.operations : operation.cache == null],
    ))
    error_message = "routes[*].cache and contract.operations[*].cache need cache, the cache of the stage: set cache = {} for one of 0.5 GB."
  }

  # AWS charges the cache by the hour, also when no route asks for it.
  validation {
    condition = var.cache == null ? true : anytrue(concat(
      [for route in var.routes : route.cache != null],
      var.contract == null ? [] : [for operation in var.contract.operations : operation.cache != null],
    ))
    error_message = "cache is charged by the hour, and keeps only the answers of the routes that ask for it: set routes[*].cache or contract.operations[*].cache on at least one, or leave cache out."
  }
}

variable "web_acl" {
  description = <<-EOT
    `{ arn = <ARN of a regional web ACL of AWS WAF> }`, which checks every request to the stage, or null for none.

    Another one takes the place of the first after a few seconds with none, because the old one comes off before the new one goes on. A new API without `domain` answers at the address of AWS for a few seconds before the web ACL is on, and a `domain` only leads to the API after it is. A renamed `stage_name` is the exception: the old stage, which the domain still leads to, has none for a few seconds. AWS does not document what the stage answers when it cannot reach AWS WAF, and gives no choice about it: the `wafError` field of the access logs tells when it happens.
  EOT
  type = object({
    arn = string
  })
  default = null

  validation {
    condition     = var.web_acl == null ? true : can(regex("^arn:aws[a-z-]*:wafv2:[a-z0-9-]+:[0-9]{12}:regional/webacl/.+$", var.web_acl.arn))
    error_message = "web_acl.arn must be the ARN of a regional web ACL of AWS WAF, such as \"arn:aws:wafv2:us-east-1:123456789012:regional/webacl/main/11111111-2222-3333-4444-555555555555\". One of the CLOUDFRONT scope, with global/webacl in its ARN, only goes on a CloudFront distribution."
  }
}

variable "policy" {
  description = <<-EOT
    `{ json = <resource policy of the API> }`, such as to let another account call it, or only some addresses, of up to 8,192 characters, or null. A private API has one by default, which the given one replaces.

    A policy that lets anyone in, as the one of a private API does through its endpoints, also lets in a request that a `lambda` authorizer neither allows nor denies: have the function answer with a Deny to refuse.
  EOT
  type = object({
    json = string
  })
  default = null

  validation {
    condition     = var.policy == null ? true : can(jsondecode(var.policy.json).Statement)
    error_message = "policy.json must be the JSON of a resource policy, with its Statement, such as jsonencode({ Version = \"2012-10-17\", Statement = [...] })."
  }
}

variable "private" {
  description = <<-EOT
    Makes the API private, which only answers through endpoints of `execute-api` in a network, or null for a public one. Its addresses are always IPv4 and IPv6. Without `domain`, the `url` output goes through the first of the endpoints.

    Unless `policy` is given, the module writes one that lets in every request that comes through these endpoints, and no other. With it:

    - a route of `iam` takes every identity of the account of the API, with or without `execute-api:Invoke`, and every identity of another account that its own account allows to invoke the API;
    - a `lambda` authorizer that answers with neither an Allow nor a Deny of the route lets the request in, so have it answer with a Deny.

    Give `policy`, which replaces the one of the module, to say who.

    With `domain`, a private API answers at a name of your own, which takes long: AWS takes about 15 minutes to create the domain, which the `apply` waits for, and about another 15 for an endpoint to find it, which it does not. The `apply` ends before the name answers.

    With the private DNS of an endpoint of `execute-api` on, as the `vpc` module has it, nothing in that network reaches a public API by the address that AWS gives it, `<id>.execute-api.<region>.amazonaws.com`. The custom domain name of a public API keeps working.

    A private API that turns public takes a second `apply`, because the first one leaves its endpoints in the state (https://github.com/hashicorp/terraform-provider-aws/issues/42169).

    - `vpc_endpoint_ids`: IDs of the interface endpoints of `execute-api` that reach the API, at least one.
  EOT
  type = object({
    vpc_endpoint_ids = list(string)
  })
  default = null

  validation {
    condition     = var.private == null ? true : try(length(var.private.vpc_endpoint_ids) > 0 && alltrue([for id in var.private.vpc_endpoint_ids : startswith(id, "vpce-")]), false)
    error_message = "private.vpc_endpoint_ids must have at least one ID of an interface endpoint of execute-api, such as \"vpce-0123456789abcdef0\"."
  }
}

variable "vpc_link" {
  description = <<-EOT
    Creates a VPC link to the private network, through which the `load_balancer` integrations go, with a security group of its own, named `<name>-vpc-link`, which lets no traffic in. Leave it out and set `vpc_link_id` to use a link that exists. AWS takes links only in some availability zones of a region, 10 per region, and turns one off after 60 days without traffic: the requests then fail for a few minutes, while it comes back. Changing the subnets creates a new link before the old one goes.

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
    Custom domain the API answers at, or null for none. With it, the address that AWS gives the API closes, unless `execute_api_endpoint` is true, and the `url` and `host` outputs are those of the domain. The module writes no DNS record.

    - `name`: the domain, such as `api.example.com`, in lowercase and without a final dot. `*.example.com` takes every name under `example.com`: it needs a certificate of ACM validated by DNS or by email, and `url` and `host` then keep the `*`, in whose place callers put any name.
    - `id`: ID of a private domain that exists, only to map a private API to it, as the output `domain_id` of the API that created it.
    - `path`: path of the domain that leads to the API, such as `shop` or `shop/v1`, with no slash at either end. Defaults to `""`, the whole domain. Each API on a domain takes a path of its own.
    - `certificate`: `{ arn = <ARN of a certificate> }`. With it, the module creates the domain: regional, or private for a private API. The certificate is from ACM, in the region of the API, already issued and covering `name`: a server certificate of IAM does not serve. Without it, the module only maps the API to a domain that exists.
    - `security_policy`: versions of TLS that a domain that the module creates takes, `TLS_1_2`, the default, or one of the `SecurityPolicy_...` of API Gateway. `TLS_1_0` is refused. `mutual_tls`, a `path` with more than one level and an HTTP API on the same domain take `TLS_1_2`.
    - `mutual_tls`: asks every client for a certificate that the truststore trusts (mutual TLS). Only with `certificate`, because it is a setting of the domain. The address of AWS asks for none, so keep it closed.
      - `truststore_uri`: `s3://<bucket>/<key>` of the PEM file with the certificate authorities that the domain trusts.
      - `truststore_version`: version of that object, in a bucket with versioning.
      - `ownership_verification_certificate_arn`: ARN of a public certificate of ACM for `name`, which proves that the domain is yours, and which AWS requires when `certificate` was imported or issued by a private authority.

    A private API takes a name of its own without `*`, without `mutual_tls` and with one level of `path` at most. The module writes the policy of the domain, which lets in the same endpoints, and lets each of them find the name. AWS turns no public domain into a private one. An endpoint of a network cannot serve two private domains of the same name, and one that reaches a public custom domain should not be given a private one.

    Another API of this module shares the domain with `name = module.<name>.domain_name` and a `path` of its own, and, for a private one, `id = module.<name>.domain_id`. Without `certificate`, a public API takes a regional domain of the same account and region. The domain lives and dies with the API that creates it: destroying that API, or taking `certificate` off it, deletes the domain, and the addresses of the other APIs on it go with it.
  EOT
  type = object({
    name            = string
    id              = optional(string)
    path            = optional(string, "")
    certificate     = optional(object({ arn = string }))
    security_policy = optional(string, "TLS_1_2")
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

  validation {
    condition     = var.domain == null ? true : can(regex("^(TLS_1_2|SecurityPolicy_[0-9A-Za-z_]+)$", var.domain.security_policy))
    error_message = "domain.security_policy must be \"TLS_1_2\" or one of the \"SecurityPolicy_...\" of API Gateway, such as \"SecurityPolicy_TLS13_1_3_2025_09\". \"TLS_1_0\" is refused, which takes old and unsafe versions of TLS."
  }

  validation {
    condition     = var.domain == null ? true : var.domain.certificate != null ? true : var.domain.security_policy == "TLS_1_2"
    error_message = "domain.security_policy is only of a domain that the module creates with domain.certificate: a domain that exists keeps its own."
  }

  validation {
    condition     = var.domain == null ? true : var.domain.mutual_tls == null ? true : var.domain.security_policy == "TLS_1_2"
    error_message = "domain.mutual_tls is only taken with the security_policy \"TLS_1_2\"."
  }

  validation {
    condition     = var.domain == null ? true : !strcontains(var.domain.path, "/") ? true : var.domain.security_policy == "TLS_1_2"
    error_message = "domain.path with more than one level, such as \"shop/v1\", is only taken with the security_policy \"TLS_1_2\"."
  }

  validation {
    condition     = var.domain == null ? true : var.private == null ? true : var.domain.mutual_tls == null && !startswith(var.domain.name, "*.") && !strcontains(var.domain.path, "/")
    error_message = "domain of a private API takes neither mutual_tls, nor a name with \"*\", nor a path with more than one level."
  }

  validation {
    condition     = var.domain == null ? true : var.domain.id == null ? true : var.private != null && var.domain.certificate == null
    error_message = "domain.id is only of a private domain that exists, which a private API takes without certificate: leave it out of a public domain and of one that the module creates."
  }

  # The name alone does not say which one: a private name may exist more than once.
  validation {
    condition     = var.domain == null ? true : var.private == null || var.domain.certificate != null ? true : var.domain.id != null
    error_message = "domain.id must be the ID of the domain when a private API uses one that exists: the output domain_id of the module that creates it."
  }
}

variable "execute_api_endpoint" {
  description = "Whether the API answers at the address that AWS gives it, `https://<id>.execute-api.<region>.amazonaws.com/<stage_name>`. Null, the default, keeps it open without `domain` and closes it with one, so that callers reach the API only through the domain. Set to true to keep it open with `domain`, such as for a content delivery network whose origin is that address, and to false to close it without `domain`, for a domain mapped outside of the module."
  type        = bool
  default     = null
}

variable "ip_address_type" {
  description = "IP addresses the API takes requests on: `ipv4`, or `dualstack` for IPv4 and IPv6. A domain that the module creates takes the same. A private API is always `dualstack`."
  type        = string
  default     = "ipv4"
  nullable    = false

  validation {
    condition     = contains(["ipv4", "dualstack"], var.ip_address_type)
    error_message = "ip_address_type must be \"ipv4\" or \"dualstack\"."
  }
}

variable "stage_name" {
  description = "Name of the only stage of the API, which the address of AWS ends with, of up to 128 letters, digits, hyphens and underscores. Renaming it puts the new stage up before the old one goes, and moves the domain to it, but changes the address of AWS, and recreates the log group of the execution logs, which deletes its logs. Routes with `api_key_required` may get 403 for a few seconds while the plans move to the new stage. With `web_acl`, the old stage, which the domain leads to until it moves, has none for a few seconds, and in them a route with a `throttling` of its own takes the one of the stage."
  type        = string
  default     = "live"
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z_-]{1,128}$", var.stage_name))
    error_message = "stage_name must have from 1 to 128 characters, only letters, digits, hyphens and underscores."
  }
}

variable "stage_variables" {
  description = "Variables of the stage, which the document of `contract` and the mapping templates read as `$${stageVariables.<name>}`. A name has letters, digits and `_`, and a value at most 512 characters. The module adds `vpc_link_id` and one for each function, named by the key of its integration with `_` in place of each `-`, so neither `vpc_link_id` nor a key of `integrations` is taken."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for name in keys(var.stage_variables) : can(regex("^[0-9A-Za-z_]+$", name))])
    error_message = "stage_variables must have only names of letters, digits and _."
  }

  validation {
    condition     = alltrue([for value in values(var.stage_variables) : try(length(value) <= 512, false)])
    error_message = "stage_variables must give to each name a value, not null, of at most 512 characters."
  }

  validation {
    condition     = alltrue([for name in keys(var.stage_variables) : !contains(concat(["vpc_link_id"], [for key in keys(var.integrations) : replace(key, "-", "_")]), name)])
    error_message = "stage_variables must have neither vpc_link_id nor a key of integrations, with _ in place of each -: the module writes those variables."
  }
}

variable "access_logs" {
  description = <<-EOT
    Access logs of the API, one line for each request, in the log group `/aws/apigateway/<name>`. By default they are on, kept for 30 days and written in JSON, with the request ID, source IP, time, method, route, status, size, latencies and the errors of the integration, of the authorizer and of the web ACL. Neither the path, the query string nor the claims of the token are written, which may carry personal data. They take the CloudWatch role of the account, which the documentation of the module shows.

    - `enabled`: whether the API writes them. Defaults to true.
    - `retention_in_days`: days CloudWatch keeps them, and the execution logs too, of the ones it takes, or 0 to keep them forever. Defaults to 30.
    - `kms_key_arn`: ARN of a KMS key that encrypts both log groups, whose key policy must let CloudWatch Logs use it. Defaults to the encryption of CloudWatch.
    - `format`: format of each line, instead of the one of the module, with `$context.requestId`, which AWS requires, and in up to 3072 characters.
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

variable "execution_logs" {
  description = <<-EOT
    Execution logs of the API, which tell why a request, a token or a mapping template failed, in the log group `API-Gateway-Execution-Logs_<id>/<stage_name>`, which the module creates for it to have the retention and the key of `access_logs`. AWS cuts each line at 1 KB. They take the CloudWatch role of the account.

    - `level`: `ERROR`, the default, `INFO` or `OFF`.
    - `write_bodies`: whether they carry the bodies and headers of the requests and answers as they are, personal data included. Defaults to false.
  EOT
  type = object({
    level        = optional(string, "ERROR")
    write_bodies = optional(bool, false)
  })
  default  = {}
  nullable = false

  validation {
    condition     = contains(["ERROR", "INFO", "OFF"], var.execution_logs.level)
    error_message = "execution_logs.level must be \"ERROR\", \"INFO\" or \"OFF\"."
  }

  validation {
    condition     = var.execution_logs.level != "OFF" || !var.execution_logs.write_bodies
    error_message = "execution_logs.write_bodies is only of a log that is on: set level to \"ERROR\" or \"INFO\", or leave write_bodies out."
  }
}

variable "xray_tracing" {
  description = "Whether the stage sends traces to AWS X-Ray, which AWS charges for."
  type        = bool
  default     = false
  nullable    = false
}

variable "detailed_metrics" {
  description = "Whether CloudWatch keeps metrics of each route, besides the ones of the whole API, which AWS charges for."
  type        = bool
  default     = false
  nullable    = false
}

variable "gateway_responses" {
  description = <<-EOT
    Changes to the errors that API Gateway answers by itself, by type, such as `THROTTLED`, `ACCESS_DENIED` or `DEFAULT_4XX`, of the gateway response types of AWS. With `cors`, they also carry its headers. What is written here and in `cors` wins over the `x-amazon-apigateway-gateway-responses` of a contract, type by type and field by field. A `status_code` of `DEFAULT_4XX` or `DEFAULT_5XX` also changes the ones of the other errors of its class. AWS says it does not take changes to the answer of a request that is too large (413), although it accepts the type `REQUEST_TOO_LARGE`.

    - `status_code`: status of the answer. Defaults to the one of AWS.
    - `headers`: headers of the answer, by name, each one a constant.
    - `body`: body of the answer, as a mapping template. Defaults to `{"message":$context.error.messageString}`.
  EOT
  type = map(object({
    status_code = optional(number)
    headers     = optional(map(string), {})
    body        = optional(string)
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for type in keys(var.gateway_responses) : contains(local.gateway_response_types, type)])
    error_message = "gateway_responses must have only keys that are types of gateway response of AWS: ${join(", ", local.gateway_response_types)}."
  }
}

variable "binary_media_types" {
  description = "Content types that pass as binary, such as `image/png`, or `*/*` for all. A function then receives their bodies in base64, and may answer an image with one. Only the first type of `Accept` decides whether an answer goes out as binary, and a browser sends several: for a browser, AWS asks for `*/*`. A mapping template takes no binary body, so `integrations[*].service` with a template takes none of these types."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "minimum_compression_size_in_bytes" {
  description = "Size, in bytes, from which an answer is compressed for a caller that accepts it, a whole number from 0 to 10485760, or null to compress none."
  type        = number
  default     = null

  validation {
    condition = var.minimum_compression_size_in_bytes == null ? true : (
      var.minimum_compression_size_in_bytes >= 0 && var.minimum_compression_size_in_bytes <= 10485760 &&
      floor(var.minimum_compression_size_in_bytes) == var.minimum_compression_size_in_bytes
    )
    error_message = "minimum_compression_size_in_bytes must be a whole number from 0 to 10485760, or null to compress none."
  }
}

variable "tags" {
  description = "Tags of everything that takes them: the API, the stage, the log groups, the domain, the VPC link and its security group, the usage plans and the stacks of the clients, with their keys."
  type        = map(string)
  default     = {}
  nullable    = false
}
