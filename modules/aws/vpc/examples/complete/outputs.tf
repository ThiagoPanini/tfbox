output "vpc_id" {
  description = "ID of the VPC."
  value       = module.vpc.vpc_id
}

output "arn" {
  description = "ARN of the VPC."
  value       = module.vpc.arn
}

output "cidr_block" {
  description = "Range of addresses of the VPC."
  value       = module.vpc.cidr_block
}

output "public_subnet_ids" {
  description = "IDs of the public subnets."
  value       = module.vpc.public_subnet_ids
}

output "private_subnet_ids" {
  description = "IDs of the private subnets."
  value       = module.vpc.private_subnet_ids
}

output "isolated_subnet_ids" {
  description = "IDs of the isolated subnets."
  value       = module.vpc.isolated_subnet_ids
}

output "subnet_cidr_blocks" {
  description = "Range of each subnet, by layer and by zone."
  value       = module.vpc.subnet_cidr_blocks
}

output "public_route_table_id" {
  description = "ID of the route table of the public subnets."
  value       = module.vpc.public_route_table_id
}

output "private_route_table_ids" {
  description = "IDs of the route tables of the private subnets, by zone."
  value       = module.vpc.private_route_table_ids
}

output "isolated_route_table_id" {
  description = "ID of the route table of the isolated subnets."
  value       = module.vpc.isolated_route_table_id
}

output "internet_gateway_id" {
  description = "ID of the internet gateway."
  value       = module.vpc.internet_gateway_id
}

output "nat_public_ips" {
  description = "Public IP addresses of the NAT gateways, by zone."
  value       = module.vpc.nat_public_ips
}

output "gateway_endpoint_ids" {
  description = "IDs of the endpoints of S3 and DynamoDB, by service."
  value       = module.vpc.gateway_endpoint_ids
}

output "gateway_endpoint_prefix_list_ids" {
  description = "IDs of the prefix lists of S3 and DynamoDB, by service."
  value       = module.vpc.gateway_endpoint_prefix_list_ids
}

output "interface_endpoint_ids" {
  description = "IDs of the interface endpoints, by key."
  value       = module.vpc.interface_endpoint_ids
}

output "interface_endpoint_dns" {
  description = "DNS name of each interface endpoint and the ID of its hosted zone, by key."
  value       = module.vpc.interface_endpoint_dns
}

output "endpoint_security_group_id" {
  description = "ID of the security group of the interface endpoints."
  value       = module.vpc.endpoint_security_group_id
}

output "log_group_name" {
  description = "Name of the log group of the flow log."
  value       = module.vpc.log_group_name
}

output "log_group_arn" {
  description = "ARN of the log group of the flow log."
  value       = module.vpc.log_group_arn
}

output "written_ranges_vpc_id" {
  description = "ID of the VPC with written ranges."
  value       = module.written_ranges.vpc_id
}

output "written_ranges_subnet_cidr_blocks" {
  description = "Range of each subnet of the VPC with written ranges, by layer and by zone."
  value       = module.written_ranges.subnet_cidr_blocks
}

output "written_ranges_nat_public_ips" {
  description = "Public IP addresses of the NAT gateways of the VPC with written ranges, by zone."
  value       = module.written_ranges.nat_public_ips
}
