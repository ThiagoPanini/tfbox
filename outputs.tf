output "vpc_id" {
  description = "ID of the VPC, such as for the `vpc_id` of a security group. It waits for nothing else, so a security group can be created along with the VPC."
  value       = aws_vpc.this.id
}

output "arn" {
  description = "ARN of the VPC."
  value       = aws_vpc.this.arn
}

output "cidr_block" {
  description = "Range of addresses of the VPC."
  value       = aws_vpc.this.cidr_block
}

output "public_subnet_ids" {
  description = "IDs of the public subnets, in the order of `availability_zones`, such as for the `subnet_ids` of a load balancer that faces the internet. What receives them waits for their route to the internet gateway and for the free endpoints."
  value       = [for zone in var.availability_zones : aws_subnet.public[zone].id]

  # Whoever receives a subnet starts in it right away, so its way out has to exist first.
  depends_on = [aws_route.public_internet, aws_route_table_association.public, aws_vpc_endpoint_route_table_association.gateway]
}

output "private_subnet_ids" {
  description = "IDs of the private subnets, in the order of `availability_zones`, such as for the `subnet_ids` of a service or of a VPC link. What receives them waits for the route to the NAT gateway and for the endpoints, so a service does not start before it can pull its image."
  value       = [for zone in var.availability_zones : aws_subnet.private[zone].id]

  depends_on = [
    aws_internet_gateway.this, aws_route.private_nat, aws_route_table_association.private,
    aws_vpc_endpoint_route_table_association.gateway, aws_vpc_endpoint.interface, aws_vpc_security_group_ingress_rule.endpoints,
  ]
}

output "isolated_subnet_ids" {
  description = "IDs of the isolated subnets, in the order of `availability_zones`, such as for the subnet group of a database. These subnets only reach what is inside of the VPC."
  value       = [for zone in var.availability_zones : aws_subnet.isolated[zone].id]

  depends_on = [aws_route_table_association.isolated]
}

output "subnet_cidr_blocks" {
  description = "Range of each subnet, by layer, `public`, `private` and `isolated`, and then by zone, for rules written outside of the module."
  value = {
    public   = { for zone, subnet in aws_subnet.public : zone => subnet.cidr_block }
    private  = { for zone, subnet in aws_subnet.private : zone => subnet.cidr_block }
    isolated = { for zone, subnet in aws_subnet.isolated : zone => subnet.cidr_block }
  }
}

output "public_route_table_id" {
  description = "ID of the route table of the public subnets, for routes written outside of the module."
  value       = aws_route_table.public.id
}

output "private_route_table_ids" {
  description = "IDs of the route tables of the private subnets, by zone, for routes written outside of the module, such as the one to a NAT instance."
  value       = { for zone, table in aws_route_table.private : zone => table.id }
}

output "isolated_route_table_id" {
  description = "ID of the route table of the isolated subnets, which only has the route inside of the VPC."
  value       = aws_route_table.isolated.id
}

output "internet_gateway_id" {
  description = "ID of the internet gateway, for a route table created outside of the module."
  value       = aws_internet_gateway.this.id
}

output "nat_public_ips" {
  description = "Public IP addresses of the NAT gateways, by their zone, to give to whoever filters by the address that the requests come from."
  value       = { for zone, nat in aws_nat_gateway.this : zone => nat.public_ip }
}

output "gateway_endpoint_ids" {
  description = "IDs of the endpoints of S3 and DynamoDB, by service."
  value       = { for service, endpoint in aws_vpc_endpoint.gateway : service => endpoint.id }
}

output "gateway_endpoint_prefix_list_ids" {
  description = "IDs of the prefix lists of S3 and DynamoDB, by service, for a rule of a security group that only lets out to one of them."
  value       = { for service, endpoint in aws_vpc_endpoint.gateway : service => endpoint.prefix_list_id }
}

output "interface_endpoint_ids" {
  description = "IDs of the interface endpoints, by the key of `interface_endpoints`, for a policy written outside of the module."
  value       = { for service, endpoint in aws_vpc_endpoint.interface : service => endpoint.id }
}

output "interface_endpoint_dns" {
  description = <<-EOT
    DNS name of each interface endpoint and the ID of the hosted zone of that name, by the key of `interface_endpoints`. The name is the one that answers in every zone of the endpoint. It is the target of a record that gives a name of your own to what the endpoint reaches, such as a private API of API Gateway. That record goes in a private hosted zone of the VPC, as an alias:

    ```
    resource "aws_route53_record" "api" {
      zone_id = aws_route53_zone.private.zone_id
      name    = "api.example.com"
      type    = "A"

      alias {
        name                   = module.vpc.interface_endpoint_dns["execute-api"].dns_name
        zone_id                = module.vpc.interface_endpoint_dns["execute-api"].zone_id
        evaluate_target_health = true
      }
    }
    ```
  EOT
  value = {
    for service, endpoint in aws_vpc_endpoint.interface :
    service => { dns_name = endpoint.dns_entry[0].dns_name, zone_id = endpoint.dns_entry[0].hosted_zone_id }
  }
}

output "endpoint_security_group_id" {
  description = "ID of the security group of the interface endpoints, or null when there is none."
  value       = one(aws_security_group.endpoints[*].id)
}

output "log_group_name" {
  description = "Name of the log group of the flow log, for queries and alarms, or null when the flow log is off or goes to a bucket."
  value       = one(aws_cloudwatch_log_group.flow_log[*].name)
}

output "log_group_arn" {
  description = "ARN of the log group of the flow log, or null when the flow log is off or goes to a bucket."
  value       = one(aws_cloudwatch_log_group.flow_log[*].arn)
}
