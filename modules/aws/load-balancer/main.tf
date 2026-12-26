/**
 * Creates an Application Load Balancer and its HTTP listener, for several services
 * to share. It is internal and protected against deletion, and answers 404, with no
 * body, to a request that no service takes.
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
 *   name               = "main"
 *   type               = "application"
 *   subnet_ids         = var.subnet_ids
 *   security_group_ids = [aws_security_group.load_balancer.id]
 *
 *   http = { redirect_to_https = false }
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
 *     security_group_id = aws_security_group.load_balancer.id
 *     rule = {
 *       listener_arn = module.load_balancer.http_listener_arn
 *       hosts        = ["orders.example.com"]
 *     }
 *   }
 * }
 * ```
 *
 * With `load_balancer.security_group_id`, the service writes the rules that let the
 * traffic go from the load balancer to its tasks. The rule that lets the clients in
 * to the load balancer is yours, in the security group that you give it.
 *
 * Changing `name`, `type` or `internal` recreates the load balancer, with another
 * DNS name. With the protection on, AWS refuses that, and a destroy too. The refusal
 * only comes after Terraform has deleted the listener, which returns in the next
 * apply without the change. To recreate or delete the load balancer on purpose takes
 * two steps: apply with `deletion_protection = false`, and only then make the change
 * or run the destroy.
 *
 * Trivy reports two options that have to be asked for: plain HTTP, as `AWS-0054`, and
 * `internal = false`, as `AWS-0053`. If you scan your code with it, accept each one
 * with an ignore comment for that ID, on the line above the `module` block. It is
 * valid for that call alone.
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
  security_groups    = var.security_group_ids

  enable_deletion_protection = var.deletion_protection

  enable_http2               = true
  drop_invalid_header_fields = true
  desync_mitigation_mode     = "defensive"
  idle_timeout               = var.idle_timeout

  tags = var.tags
}

resource "aws_lb_listener" "http" {
  count = var.http == null ? 0 : 1

  load_balancer_arn = aws_lb.this.arn
  port              = var.http.port
  protocol          = "HTTP"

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
