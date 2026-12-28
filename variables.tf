variable "name" {
  description = "Name of the load balancer and of the security group that `security_group` creates, with up to 32 letters, digits and hyphens. It must be unique in the account and region. Changing it recreates the load balancer, with another DNS name."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z]([0-9A-Za-z-]*[0-9A-Za-z])?$", var.name))
    error_message = "name must have only letters, digits and hyphens, with a letter or digit at both ends."
  }

  validation {
    condition     = length(var.name) <= 32
    error_message = "name must have at most 32 characters."
  }

  validation {
    condition     = !startswith(var.name, "internal-")
    error_message = "name must not start with \"internal-\", which AWS reserves."
  }
}

variable "type" {
  description = "Type of the load balancer: `application`, for HTTP and HTTPS, or `network`, for TCP and TLS. Changing it recreates the load balancer, with another DNS name. When services of the same configuration use the load balancer, change `name` too, because the new one is created before the old one is deleted."
  type        = string
  nullable    = false

  validation {
    condition     = contains(["application", "network"], var.type)
    error_message = "type must be \"application\" or \"network\"."
  }
}

variable "subnet_ids" {
  description = <<-EOT
    IDs of the subnets of the load balancer, each in a different availability zone: at least two for an Application Load Balancer, and at least one for a Network one. They must cover the zones of the subnets of the services: a task in a zone that the load balancer does not have never becomes healthy.

    A Network Load Balancer takes a new subnet in place, but taking one out, or exchanging it for another, recreates the load balancer, with another DNS name. Change `name` in the same apply. With the old name, Terraform plans the exchange as an update, which AWS refuses. And when services of the same configuration use the load balancer, the new one is created before the old one is deleted.
  EOT
  type        = list(string)
  nullable    = false
}

variable "internal" {
  description = "Whether the load balancer has only private addresses. Set to false, with public subnets, to open it to the internet. Changing it recreates the load balancer, with another DNS name. When services of the same configuration use the load balancer, change `name` too, because the new one is created before the old one is deleted."
  type        = bool
  default     = true
  nullable    = false
}

variable "security_group_ids" {
  description = "IDs of existing security groups for the load balancer, at least one unless `security_group` is set. Together, the groups must let the clients in, on the ports of the listeners, and the load balancer out to the services. AWS only gives a Network Load Balancer its first group at the creation, so importing one without any and applying recreates it."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = length(var.security_group_ids) >= 1 || var.security_group != null
    error_message = "security_group_ids must have at least one security group, unless security_group is set. Without any, AWS would put an Application Load Balancer in the default group of the VPC, and leave a Network Load Balancer without a group for good."
  }
}

variable "security_group" {
  description = <<-EOT
    Security group that the module creates for this load balancer alone, or null to create none. The load balancer uses it along with the ones of `security_group_ids`.

    - `vpc_id`: ID of the VPC of the subnets.
    - `ingress_rules`: who may connect to the load balancer, on the ports of the listeners. Set to `{}` to let nobody in.
    - `egress_rules`: where the load balancer may connect to. Defaults to none, which is enough for the services of the `ecs-service` module: each one writes the rule that lets the load balancer out to its tasks.

    A rule is identified in the state by its key. To rename a key, use `terraform state mv` first: AWS refuses a rule equal to one that the group already has. Each rule has exactly one of the last four attributes:

    - `description`: what the rule is for.
    - `ip_protocol`: `tcp`, `udp`, `icmp`, `icmpv6`, the number of another protocol, or `-1` for all of them.
    - `from_port`: first port, or the type with ICMP. Leave it out with `-1`.
    - `to_port`: last port, included, or the code with ICMP. Leave it out with `-1`.
    - `cidr_ipv4`: range of IPv4 addresses, such as `10.0.0.0/16`.
    - `cidr_ipv6`: range of IPv6 addresses, such as `fd00:1234::/32`. The load balancer only has IPv4 addresses, so such a rule has no effect on it.
    - `prefix_list_id`: ID of a prefix list, such as the one AWS keeps with the addresses of CloudFront.
    - `referenced_security_group_id`: ID of another security group, for the resources that use it.
  EOT
  type = object({
    vpc_id = string
    ingress_rules = map(object({
      description                  = optional(string)
      ip_protocol                  = string
      from_port                    = optional(number)
      to_port                      = optional(number)
      cidr_ipv4                    = optional(string)
      cidr_ipv6                    = optional(string)
      prefix_list_id               = optional(string)
      referenced_security_group_id = optional(string)
    }))
    egress_rules = optional(map(object({
      description                  = optional(string)
      ip_protocol                  = string
      from_port                    = optional(number)
      to_port                      = optional(number)
      cidr_ipv4                    = optional(string)
      cidr_ipv6                    = optional(string)
      prefix_list_id               = optional(string)
      referenced_security_group_id = optional(string)
    })), {})
  })
  default = null

  validation {
    condition = var.security_group == null ? true : alltrue([
      for rule in var.security_group.ingress_rules :
      length(compact([rule.cidr_ipv4, rule.cidr_ipv6, rule.prefix_list_id, rule.referenced_security_group_id])) == 1
    ])
    error_message = "security_group.ingress_rules[*] must have exactly one of cidr_ipv4, cidr_ipv6, prefix_list_id and referenced_security_group_id."
  }

  validation {
    condition = var.security_group == null ? true : alltrue([
      for rule in var.security_group.egress_rules :
      length(compact([rule.cidr_ipv4, rule.cidr_ipv6, rule.prefix_list_id, rule.referenced_security_group_id])) == 1
    ])
    error_message = "security_group.egress_rules[*] must have exactly one of cidr_ipv4, cidr_ipv6, prefix_list_id and referenced_security_group_id."
  }
}

variable "https" {
  description = <<-EOT
    HTTPS listener of an Application Load Balancer, or null to create none.

    - `certificate_arn`: ARN of the default certificate: one from ACM, already issued and in the region of the load balancer, such as the `arn` of the `acm-certificate` module, or a server certificate from IAM. The listener uses it when the client asks for no domain, or for one that no other certificate has. The certificate of a service is added next to it, by the service.
    - `ssl_policy`: security policy, which says the TLS versions and the ciphers that the listener accepts. Defaults to `ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09`, the one AWS recommends, with TLS 1.2 and 1.3.
    - `port`: port the listener takes requests on. Defaults to 443.
  EOT
  type = object({
    certificate_arn = string
    ssl_policy      = optional(string, "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09")
    port            = optional(number, 443)
  })
  default = null

  validation {
    condition     = var.type != "network" || var.https == null
    error_message = "https must be null when type is \"network\", because each service brings its own listener to a Network Load Balancer."
  }

  validation {
    condition     = var.https == null ? true : can(regex("^arn:aws[a-z-]*:(acm:[a-z0-9-]+:[0-9]{12}:certificate|iam::[0-9]{12}:server-certificate)/.+$", var.https.certificate_arn))
    error_message = "https.certificate_arn must be the ARN of an ACM certificate or of an IAM server certificate."
  }
}

variable "http" {
  description = <<-EOT
    HTTP listener of an Application Load Balancer, or null for nothing to take plain HTTP. An Application Load Balancer must have `https`, `http` or both.

    - `port`: port the listener takes requests on. Defaults to 80.
    - `redirect_to_https`: whether the listener only sends the client to the port of `https`, so that the rules of the services go in the HTTPS listener. Defaults to true, so that plain HTTP, which anyone on the way can read, is never taken by omission. Without `https`, it must be set to false, and the listener takes the rules of the services.
  EOT
  type = object({
    port              = optional(number, 80)
    redirect_to_https = optional(bool, true)
  })
  default = null

  validation {
    condition     = var.type != "network" || var.http == null
    error_message = "http must be null when type is \"network\", because each service brings its own listener to a Network Load Balancer."
  }

  validation {
    condition     = var.type != "application" || var.https != null || var.http != null
    error_message = "https, http or both must be given when type is \"application\". Without a listener, the load balancer would take no request."
  }

  validation {
    condition     = var.http == null ? true : !var.http.redirect_to_https || var.https != null
    error_message = "http.redirect_to_https must be false without https, because there is no HTTPS listener to send the client to."
  }
}

variable "idle_timeout" {
  description = "Time a connection to an Application Load Balancer stays open with no data going through, from 1 to 4000 seconds, or null for the 60 seconds of AWS. The application must keep its idle connections for longer, or a request may reach it on a connection that it has just closed."
  type        = number
  default     = null

  validation {
    condition     = var.type != "network" || var.idle_timeout == null
    error_message = "idle_timeout must be null when type is \"network\", because only an Application Load Balancer has it."
  }
}

variable "cross_zone" {
  description = "Whether the address of a Network Load Balancer in each zone sends connections to the tasks of every zone, or null for true. With false, it only sends them to the tasks of its own zone, which saves the charge for data between zones, and a zone without a healthy task takes no connection. An Application Load Balancer always reaches every zone."
  type        = bool
  default     = null

  validation {
    condition     = var.type != "application" || var.cross_zone == null
    error_message = "cross_zone must be null when type is \"application\", because only a Network Load Balancer can turn it off."
  }
}

variable "addresses" {
  description = <<-EOT
    Fixed addresses of a Network Load Balancer, for clients that only allow known addresses. The key is the ID of a subnet of `subnet_ids`. A subnet that is left out gets an address that AWS picks. Defaults to none.

    An address goes in along with its subnet. Giving, changing or taking out the address of a subnet that the load balancer already has recreates the load balancer, with another DNS name. Change `name` in the same apply, because with the old name Terraform plans an update, which AWS refuses.

    When services of the same configuration use the load balancer, whatever recreates it must also change every address, because the new one is created before the old one gives them back.

    Each item has exactly one of the two attributes:

    - `allocation_id`: allocation ID of an Elastic IP, for a load balancer with `internal = false`.
    - `private_ipv4_address`: free address of the subnet, for an internal load balancer. AWS keeps for itself the first four addresses of every subnet, and the last one.
  EOT
  type = map(object({
    allocation_id        = optional(string)
    private_ipv4_address = optional(string)
  }))
  default  = {}
  nullable = false

  validation {
    condition     = var.type != "application" || length(var.addresses) == 0
    error_message = "addresses must be empty when type is \"application\", because only a Network Load Balancer can have fixed addresses."
  }

  validation {
    condition = alltrue([
      for address in var.addresses : length(compact([address.allocation_id, address.private_ipv4_address])) == 1
    ])
    error_message = "addresses[*] must have exactly one of allocation_id and private_ipv4_address."
  }

  validation {
    condition     = alltrue([for subnet_id in keys(var.addresses) : contains(var.subnet_ids, subnet_id)])
    error_message = "addresses must have only keys that are in subnet_ids."
  }
}

variable "deletion_protection" {
  description = "Whether AWS refuses to delete the load balancer, and so to recreate it. To do either on purpose, first apply with false."
  type        = bool
  default     = true
  nullable    = false
}

variable "logs" {
  description = <<-EOT
    Logs of the load balancer, sent to an existing S3 bucket, or null for none. Going back to null turns off what was on.

    The bucket must be in the region of the load balancer. Its policy must let AWS write under `<prefix>/AWSLogs/<account ID>/`, or under `AWSLogs/<account ID>/` without a prefix. The rest depends on the type:

    - An Application Load Balancer writes as `logdelivery.elasticloadbalancing.amazonaws.com`, and only accepts a bucket encrypted with SSE-S3.
    - A Network Load Balancer writes as `delivery.logs.amazonaws.com`, which must also be able to read the ACL of the bucket. It accepts a bucket encrypted with SSE-S3 or with a KMS key of yours.

    When a log of an Application Load Balancer is turned on, AWS writes a test file to the bucket, and refuses the load balancer if the policy does not let it. With either type, when the same configuration creates the bucket policy, put it in the `depends_on` of the `module` block.

    The attributes are:

    - `bucket`: name of the bucket.
    - `prefix`: start of the name of every file, which must not contain `AWSLogs`. Defaults to none.
    - `access`: whether to send the access logs, about each request. A Network Load Balancer only writes them for its TLS listeners. Defaults to true.
    - `connection`: whether to send the connection logs, about each connection of a client and why its TLS failed. Only for an Application Load Balancer. Defaults to false.
    - `health_check`: whether to send the health check logs, about each check of a target and why it failed. Only for an Application Load Balancer. Defaults to false.
  EOT
  type = object({
    bucket       = string
    prefix       = optional(string)
    access       = optional(bool, true)
    connection   = optional(bool, false)
    health_check = optional(bool, false)
  })
  default = null

  validation {
    condition     = var.type != "network" || !try(var.logs.connection, false)
    error_message = "logs.connection must be false when type is \"network\", because only an Application Load Balancer has connection logs."
  }

  validation {
    condition     = var.type != "network" || !try(var.logs.health_check, false)
    error_message = "logs.health_check must be false when type is \"network\", because only an Application Load Balancer has health check logs."
  }
}

variable "tags" {
  description = "Tags of the load balancer, of its listeners and of its security group, but not of the rules of the group."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "web_acl" {
  description = <<-EOT
    Web ACL of AWS WAF that filters every request to an Application Load Balancer, or null for none. The module associates it and does not create it: the `waf-web-acl` module does.

    - `arn`: ARN of a web ACL with the REGIONAL scope, in the region of the load balancer, such as the `arn` of the `waf-web-acl` module.
    - `fail_open`: whether a load balancer that cannot reach AWS WAF passes the requests on, without filtering them. Defaults to false, and then it answers them with an HTTP 500 error.

    In a new load balancer, the ingress rules of `security_group` are only created after the web ACL is on, so their ports do not open before it. A rule of a group of yours does not wait for it, and neither does one that something else writes in the created group, such as the VPC link of an API.

    Changing `arn` deletes the association and only then creates the new one, so the load balancer is without a web ACL for a few seconds. Do not name the module in a `depends_on`, as in `depends_on = [module.load_balancer]`. With something there that has `create_before_destroy`, Terraform does the two in the other order, and the load balancer stays without a web ACL until another apply.

    If a resource of yours already associates a web ACL with the load balancer, bring it to the module in the same apply that sets `web_acl`: delete the resource, and add this block, with the names that you gave to both. The plan then changes nothing. Without it, the apply creates one association and deletes the other, which can leave the load balancer without a web ACL.

    ```hcl
    moved {
      from = aws_wafv2_web_acl_association.main
      to   = module.load_balancer.aws_wafv2_web_acl_association.this[0]
    }
    ```
  EOT
  type        = object({ arn = string, fail_open = optional(bool, false) })
  default     = null

  validation {
    condition     = var.type != "network" || var.web_acl == null
    error_message = "web_acl must be null when type is \"network\", because AWS WAF does not filter a Network Load Balancer."
  }

  validation {
    condition     = var.web_acl == null ? true : can(regex("^arn:aws[a-z-]*:wafv2:[a-z0-9-]+:[0-9]{12}:regional/webacl/.+$", var.web_acl.arn))
    error_message = "web_acl.arn must be the ARN of a web ACL with the REGIONAL scope, in the region of the load balancer, such as \"arn:aws:wafv2:us-east-1:123456789012:regional/webacl/main/11111111-2222-3333-4444-555555555555\"."
  }
}
