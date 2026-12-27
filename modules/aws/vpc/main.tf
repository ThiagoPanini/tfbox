/**
 * Creates a VPC with three layers of subnets, repeated in each Availability Zone: public,
 * private and isolated. S3 and DynamoDB are reached from inside of AWS, at no cost, and
 * nothing is charged while idle until a NAT gateway or an endpoint of another service is
 * asked for.
 *
 * ```hcl
 * module "vpc" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/vpc/vX.Y.Z"
 *
 *   name               = "apps"
 *   cidr_block         = "10.0.0.0/16"
 *   availability_zones = ["us-east-1a", "us-east-1b"]
 *
 *   # Internet for what has no public IP. Charged by the hour.
 *   nat_gateways = { "us-east-1a" = {} }
 * }
 * ```
 *
 * What goes in each layer:
 *
 * - **Public**, with a route to the internet gateway: a load balancer that faces the internet,
 *   the NAT gateways and a task with a public IP of its own. No subnet gives a public IP by
 *   itself, so a task there needs `assign_public_ip = true`.
 * - **Private**: services and functions, which nobody outside reaches. They only reach the
 *   internet through a NAT gateway, and reach S3 and DynamoDB even without one. A task with
 *   neither a public IP in a public subnet nor a NAT gateway for a private one cannot pull
 *   its image.
 * - **Isolated**: databases. It has no way out, not even with a NAT gateway, and no free
 *   endpoint. It is there from the first apply, because AWS does not let a database move to
 *   another layer of the same VPC.
 *
 * A NAT gateway and each paid endpoint are charged by the hour and by the GB
 * (https://aws.amazon.com/vpc/pricing/ and https://aws.amazon.com/privatelink/pricing/).
 *
 * `flow_log = {}` records the connections of the VPC in a log group that the module creates,
 * for 30 days, and `flow_log.s3` sends them to a bucket instead, for half the price. It is off
 * by default and charged by the GB.
 *
 * The range of the VPC is divided into four layers of eight zones, and the fourth is free.
 * The place of a subnet comes from its layer and from the letter of its zone, so adding,
 * removing or reordering zones never changes the subnets of the others. In `10.0.0.0/16`,
 * each subnet is a `/21`: the public one of zone `a` is `10.0.0.0/21`, the private one of
 * zone `b` is `10.0.72.0/21`. `subnet_cidr_blocks` writes the ranges instead, to follow a
 * plan of addresses that already exists. Write the names of the zones too, instead of reading
 * them from a data source: a new zone of the region would change the VPC. Changing
 * `cidr_block` recreates everything. To change the range, create another VPC next to this one
 * and move what is in it.
 *
 * Pass the subnets to whoever goes in them, such as `subnet_ids` of the `load-balancer` and
 * `ecs-service` modules. No order has to be written: what receives a subnet waits for its way
 * out, so a service does not start before it can pull its image. Do not write
 * `depends_on = [module.vpc]` in them: Terraform would then read every data source of that
 * module only in the apply, and its plan would show changes that are not there, such as a new
 * package of a function with every route that changes.
 *
 * Another way out, such as a NAT instance or a transit gateway, is a route written outside of
 * the module, with `nat_gateways` empty:
 *
 * ```hcl
 * resource "aws_route" "nat_instance" {
 *   for_each = module.vpc.private_route_table_ids
 *
 *   route_table_id         = each.value
 *   destination_cidr_block = "0.0.0.0/0"
 *   network_interface_id   = aws_instance.nat.primary_network_interface_id
 * }
 * ```
 *
 * The default security group of the VPC has no rule, so a resource without a group of its
 * own is closed, and a rule opened by hand in it shows up in the plan, which removes it. The
 * network ACLs and the main route table stay as AWS creates them.
 */

locals {
  # The zones that the VPC links of API Gateway or the VPC origins of CloudFront refuse, the two lists
  # together, by the ID of the zone, which is the same in every account, while the name is not.
  zones_without_private_integrations = [
    "ape1-az1", "apne1-az3", "apne2-az4", "cac1-az3", "cac1-az4", "euw2-az4", "euw3-az2", "use1-az3", "usw1-az2",
  ]
}

# Not inside of the check: Terraform would read such a data source again in every apply, and no plan would
# be empty.
data "aws_availability_zones" "region" {}

resource "aws_vpc" "this" {
  cidr_block           = var.cidr_block
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(var.tags, { Name = var.name })
}

# Adopted, not created: what is put in the VPC without a security group of its own lands in this one.
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id

  # Written, because a rule added by hand only shows up in the plan when these are not left out.
  ingress = []
  egress  = []

  tags = merge(var.tags, { Name = "${var.name}-default" })
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = var.name })
}

check "zones_of_private_integrations" {
  assert {
    condition = alltrue([
      for name, id in zipmap(data.aws_availability_zones.region.names, data.aws_availability_zones.region.zone_ids) :
      !contains(var.availability_zones, name) || !contains(local.zones_without_private_integrations, id)
    ])
    error_message = "A zone of availability_zones cannot be used by the VPC links of API Gateway or by the VPC origins of CloudFront. Choose another one before anything is created in it."
  }
}
