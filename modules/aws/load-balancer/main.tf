/**
 * Creates an Application or a Network Load Balancer, for several services to share. It
 * is internal, protected against deletion and always in a security group.
 * `security_group` creates one for this load balancer alone, with the rules you write
 * and no other: until one lets the clients in, nobody gets in.
 *
 * An Application Load Balancer comes with its listeners, which answer 404, with no
 * body, to a request that no service takes. `https` creates the HTTPS listener from the
 * ARN of a certificate, with the security policy that AWS recommends. `http` creates
 * the one for plain HTTP, which only sends the client to HTTPS, unless it is told to
 * serve. Without `http`, nothing listens on port 80.
 *
 * A Network Load Balancer listens on no port until a service brings its own, because
 * each port serves a single service. Its addresses can be fixed, with `addresses`.
 *
 * The module creates no target group and no listener rule: each service brings its
 * own, so a new service changes nothing here. The `ecs-service` module creates them
 * when it receives the ARN of the listener. With a certificate from the
 * `acm-certificate` module, this is the whole declaration of a cluster, an Application
 * Load Balancer and a service:
 *
 * ```hcl
 * module "cluster" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/ecs-cluster/vX.Y.Z"
 *
 *   name = "main"
 * }
 *
 * module "load_balancer" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/load-balancer/vX.Y.Z"
 *
 *   name       = "main"
 *   type       = "application"
 *   subnet_ids = var.subnet_ids
 *   https      = { certificate_arn = module.certificate.arn }
 *
 *   # Who may connect to the load balancer.
 *   security_group = {
 *     vpc_id = var.vpc_id
 *     ingress_rules = {
 *       clients = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "10.0.0.0/8" }
 *     }
 *   }
 * }
 *
 * module "orders" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/ecs-service/vX.Y.Z"
 *
 *   name               = "orders"
 *   cluster_arn        = module.cluster.arn
 *   subnet_ids         = var.subnet_ids
 *   execution_role_arn = var.execution_role_arn
 *   image              = "123456789012.dkr.ecr.us-east-1.amazonaws.com/orders:1.4.0"
 *   port               = 8080
 *
 *   # Lets the tasks out to the image and to the logs.
 *   security_group = {
 *     vpc_id = var.vpc_id
 *     egress_rules = {
 *       https = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "0.0.0.0/0" }
 *     }
 *   }
 *
 *   load_balancer = {
 *     rule           = { listener_arn = module.load_balancer.https_listener_arn, hosts = ["orders.example.com"] }
 *     security_group = { id = module.load_balancer.security_group_id }
 *   }
 * }
 * ```
 *
 * Behind a Network Load Balancer, the service receives the ARN of the load balancer and
 * creates its own listener, on the port you choose:
 *
 * ```hcl
 * load_balancer = {
 *   listener       = { load_balancer_arn = module.load_balancer.arn, port = 5432 }
 *   security_group = { id = module.load_balancer.security_group_id }
 * }
 * ```
 *
 * With `load_balancer.security_group`, the service writes the rules that let the
 * traffic go from the load balancer to its tasks. The rule that lets the clients in
 * to the load balancer is yours, in `security_group` or in a group that you give it.
 *
 * An HTTP API of the `api-gateway` module can be that client. It reaches the load
 * balancer, which stays internal, through a VPC link that it creates, and it writes the
 * rule that lets it in, so `ingress_rules` stays empty. The certificate of the HTTPS
 * listener must be from a public authority: with a self-signed one, or with one from a
 * private authority, the `apply` succeeds and the requests fail. This is the load
 * balancer of that case, with the API in front of the `orders` service:
 *
 * ```hcl
 * module "load_balancer" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/load-balancer/vX.Y.Z"
 *
 *   name       = "main"
 *   type       = "application"
 *   subnet_ids = var.subnet_ids
 *   https      = { certificate_arn = module.certificate.arn } # from a public authority
 *
 *   # No rule of yours: the API writes the one that lets it in.
 *   security_group = {
 *     vpc_id        = var.vpc_id
 *     ingress_rules = {}
 *   }
 * }
 *
 * module "api" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/api-gateway/vX.Y.Z"
 *
 *   name     = "shop"
 *   vpc_link = { vpc_id = var.vpc_id, subnet_ids = var.subnet_ids }
 *
 *   integrations = {
 *     orders = {
 *       load_balancer = {
 *         listener_arn   = module.load_balancer.https_listener_arn
 *         server_name    = "orders.example.com" # a name on the certificate
 *         security_group = { id = module.load_balancer.security_group_id }
 *       }
 *     }
 *   }
 *
 *   routes = {
 *     "ANY /orders/{proxy+}" = { integration = "orders", authorization = "iam" }
 *   }
 * }
 * ```
 *
 * With `web_acl`, AWS WAF filters every request to an Application Load Balancer, and in a
 * new one no ingress rule of `security_group` lets a client in before it does. The web ACL
 * has a module of its own, `waf-web-acl`:
 *
 * ```hcl
 * module "web_acl" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/waf-web-acl/vX.Y.Z"
 *
 *   name  = "main"
 *   scope = "REGIONAL"
 * }
 *
 * module "load_balancer" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/load-balancer/vX.Y.Z"
 *
 *   name       = "main"
 *   type       = "application"
 *   subnet_ids = var.subnet_ids
 *   https      = { certificate_arn = module.certificate.arn }
 *   web_acl    = { arn = module.web_acl.arn }
 *
 *   security_group = {
 *     vpc_id = var.vpc_id
 *     ingress_rules = {
 *       clients = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "10.0.0.0/8" }
 *     }
 *   }
 * }
 * ```
 *
 * Changing `name`, `type` or `internal` recreates the load balancer, with another DNS
 * name. So does taking a subnet out of a Network Load Balancer, or changing one of its
 * fixed addresses. When services of the same configuration use the load balancer,
 * Terraform creates the new one before it deletes the old one, and AWS refuses two with
 * the same name: change `name` along with whatever recreates it.
 *
 * With the protection on, AWS refuses to delete the load balancer, and so to recreate
 * it. The refusal only comes after Terraform has deleted the listeners and, with a new
 * name or a destroy, the rules of the created security group. To do it on purpose takes
 * two steps: apply with `deletion_protection = false`, and only then make the change or
 * run the destroy. After a refusal, turn the protection off in AWS and repeat the
 * command.
 *
 * With `logs`, the load balancer writes its logs to a bucket of yours. The module creates
 * neither the bucket nor its policy: `examples/complete` has a policy for each type.
 *
 * Trivy reports two options that have to be asked for: plain HTTP without the
 * redirect, as `AWS-0054`, and `internal = false`, as `AWS-0053`. If you scan your
 * code with it, accept each one with an ignore comment for that ID, on the line above
 * the `module` block. It is valid for that call alone.
 *
 * The module creates neither a certificate nor a domain record. The first comes from the
 * `acm-certificate` module, and the second from `route53-zone`, as an alias with the
 * outputs `dns_name` and `zone_id`.
 *
 * The first load balancer of an account requires, from whoever applies, the
 * `iam:CreateServiceLinkedRole` permission for `elasticloadbalancing.amazonaws.com`.
 */

resource "aws_lb" "this" {
  name               = var.name
  load_balancer_type = var.type
  internal           = var.internal
  ip_address_type    = "ipv4"
  subnets            = var.type == "application" ? var.subnet_ids : null
  security_groups    = concat(var.security_group_ids, aws_security_group.this[*].id)

  # Also without a fixed address, because going from one argument to the other later fails.
  dynamic "subnet_mapping" {
    for_each = var.type == "network" ? var.subnet_ids : []

    content {
      subnet_id            = subnet_mapping.value
      allocation_id        = try(var.addresses[subnet_mapping.value].allocation_id, null)
      private_ipv4_address = try(var.addresses[subnet_mapping.value].private_ipv4_address, null)
    }
  }

  enable_deletion_protection = var.deletion_protection

  enable_cross_zone_load_balancing = var.type == "network" ? coalesce(var.cross_zone, true) : null

  # The provider ignores these in a Network Load Balancer.
  enable_http2               = true
  drop_invalid_header_fields = true
  desync_mitigation_mode     = "defensive"
  idle_timeout               = var.idle_timeout
  enable_waf_fail_open       = try(var.web_acl.fail_open, false)

  # Each log that the type has is always declared, on or off, and not left to what the provider does
  # without its block. The empty bucket of a log that is off is only for the schema: AWS never
  # receives it.
  access_logs {
    enabled = try(var.logs.access, false)
    bucket  = try(var.logs.bucket, "")
    prefix  = try(var.logs.prefix, null)
  }

  # A Network Load Balancer has only the access logs. Even off, the other two would plan a change in
  # one whose state has none of them.
  dynamic "connection_logs" {
    for_each = var.type == "application" ? [try(var.logs.connection, false)] : []

    content {
      enabled = connection_logs.value
      bucket  = try(var.logs.bucket, "")
      prefix  = try(var.logs.prefix, null)
    }
  }

  dynamic "health_check_logs" {
    for_each = var.type == "application" ? [try(var.logs.health_check, false)] : []

    content {
      enabled = health_check_logs.value
      bucket  = try(var.logs.bucket, "")
      prefix  = try(var.logs.prefix, null)
    }
  }

  tags = var.tags
}

resource "aws_lb_listener" "https" {
  count = var.https == null ? 0 : 1

  load_balancer_arn = aws_lb.this.arn
  port              = var.https.port
  protocol          = "HTTPS"
  certificate_arn   = var.https.certificate_arn
  ssl_policy        = var.https.ssl_policy

  # For a request that matches the rule of no service.
  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      status_code  = "404"
    }
  }

  tags = var.tags
}

resource "aws_lb_listener" "http" {
  count = var.http == null ? 0 : 1

  load_balancer_arn = aws_lb.this.arn
  port              = var.http.port
  protocol          = "HTTP"

  default_action {
    type = var.http.redirect_to_https ? "redirect" : "fixed-response"

    dynamic "redirect" {
      for_each = var.http.redirect_to_https ? [var.https.port] : []

      content {
        protocol    = "HTTPS"
        port        = redirect.value
        status_code = "HTTP_301"
      }
    }

    # For a request that matches the rule of no service.
    dynamic "fixed_response" {
      for_each = var.http.redirect_to_https ? [] : ["404"]

      content {
        content_type = "text/plain"
        status_code  = fixed_response.value
      }
    }
  }

  tags = var.tags
}

# Never with create_before_destroy: AWS takes only the ARN of the load balancer to undo an
# association, so deleting the old one would remove the new one and leave no web ACL. That is also why
# the listeners do not wait for it. Terraform forces create_before_destroy on all that a resource with
# it depends on, and a service has such resources on the ARN of a listener. The wait is in the ingress
# rules of network.tf, which no output leads to.
resource "aws_wafv2_web_acl_association" "this" {
  count = var.web_acl == null ? 0 : 1

  resource_arn = aws_lb.this.arn
  web_acl_arn  = var.web_acl.arn
}
