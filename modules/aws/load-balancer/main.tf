/**
 * Creates an Application Load Balancer and its listeners, for several services to
 * share. It is internal and protected against deletion, and answers 404, with no
 * body, to a request that no service takes.
 *
 * `https` creates the HTTPS listener from the ARN of a certificate, with the security
 * policy that AWS recommends. `http` creates the one for plain HTTP, which only sends
 * the client to HTTPS, unless it is told to serve. Without `http`, nothing listens on
 * port 80. `security_group` creates a group for this load balancer alone, with the
 * rules you write and no other: until one lets the clients in, nobody gets in.
 *
 * The module creates no target group and no listener rule: each service brings its
 * own, so a new service changes nothing here. The `ecs-service` module creates them
 * when it receives the ARN of the listener. This is the whole declaration of a
 * cluster, a load balancer and a service:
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
 *
 *   # Who may connect to the load balancer.
 *   security_group = {
 *     vpc_id = var.vpc_id
 *     ingress_rules = {
 *       clients = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "10.0.0.0/16" }
 *     }
 *   }
 *
 *   https = { certificate_arn = var.certificate_arn }
 * }
 *
 * module "orders" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/ecs-service/vX.Y.Z"
 *
 *   name               = "orders"
 *   cluster_arn        = module.cluster.arn
 *   subnet_ids         = var.subnet_ids
 *   execution_role_arn = aws_iam_role.execution.arn
 *   image              = "123456789012.dkr.ecr.us-east-1.amazonaws.com/orders:1.4.0"
 *   port               = 8080
 *
 *   # Lets the tasks out to the image and to the logs.
 *   security_group = {
 *     vpc_id = module.load_balancer.vpc_id
 *     egress_rules = {
 *       https = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "0.0.0.0/0" }
 *     }
 *   }
 *
 *   load_balancer = {
 *     security_group = { id = module.load_balancer.security_group_id }
 *     rule = {
 *       listener_arn = module.load_balancer.https_listener_arn
 *       hosts        = ["orders.example.com"]
 *     }
 *   }
 * }
 * ```
 *
 * With `load_balancer.security_group`, the service writes the rules that let the
 * traffic go from the load balancer to its tasks. The rule that lets the clients in
 * to the load balancer is yours, in `security_group` or in a group that you give it.
 *
 * Changing `name`, `type` or `internal` recreates the load balancer, with another
 * DNS name. With the protection on, AWS refuses that, and a destroy too. The refusal
 * only comes after Terraform has deleted the listeners and, with a new name or a
 * destroy, the rules of the created security group. They return in the next apply
 * without the change. To recreate or delete the load balancer on purpose takes two
 * steps: apply with `deletion_protection = false`, and only then make the change or
 * run the destroy.
 *
 * With `logs`, the load balancer writes its logs to a bucket of yours. The module creates
 * neither the bucket nor its policy: `examples/complete` has a policy that works.
 *
 * Trivy reports two options that have to be asked for: plain HTTP without the
 * redirect, as `AWS-0054`, and `internal = false`, as `AWS-0053`. If you scan your
 * code with it, accept each one with an ignore comment for that ID, on the line above
 * the `module` block. It is valid for that call alone.
 *
 * The module creates neither a certificate nor a domain record: both come from
 * outside. The outputs `dns_name` and `zone_id` are what an alias record needs.
 *
 * The first load balancer of an account requires, from whoever applies, the
 * `iam:CreateServiceLinkedRole` permission for `elasticloadbalancing.amazonaws.com`.
 */

resource "aws_lb" "this" {
  name               = var.name
  load_balancer_type = var.type
  internal           = var.internal
  ip_address_type    = "ipv4"
  subnets            = var.subnet_ids
  security_groups    = concat(var.security_group_ids, aws_security_group.this[*].id)

  enable_deletion_protection = var.deletion_protection

  enable_http2               = true
  drop_invalid_header_fields = true
  desync_mitigation_mode     = "defensive"
  idle_timeout               = var.idle_timeout

  # Each log is always declared, on or off, and not left to what the provider does without its
  # block. The empty bucket of a log that is off is only for the schema: AWS never receives it.
  access_logs {
    enabled = try(var.logs.access, false)
    bucket  = try(var.logs.bucket, "")
    prefix  = try(var.logs.prefix, null)
  }

  connection_logs {
    enabled = try(var.logs.connection, false)
    bucket  = try(var.logs.bucket, "")
    prefix  = try(var.logs.prefix, null)
  }

  health_check_logs {
    enabled = try(var.logs.health_check, false)
    bucket  = try(var.logs.bucket, "")
    prefix  = try(var.logs.prefix, null)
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
