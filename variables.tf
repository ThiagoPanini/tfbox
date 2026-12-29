variable "name" {
  description = "Name of the VPC, in its `Name` tag. The name of everything the module creates starts with it. With the flow log in CloudWatch, up to 55 characters. Changing it renames them in place, except the security group of the interface endpoints, which is replaced. With the flow log in CloudWatch, the log group, the role, its policy and the flow log itself are also created again: the old log group is deleted with its records, and the connections made in between are not recorded."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$", var.name))
    error_message = "name must have 1 to 100 letters, digits, periods, underscores or hyphens, and start with a letter or a digit."
  }
}

variable "cidr_block" {
  description = "Range of private IPv4 addresses of the VPC, such as `10.0.0.0/16`: from `/16` to `/28`, and `/22` or larger unless `subnet_cidr_blocks` says the range of each subnet. Changing it recreates the VPC, with everything inside it. To change the range, create another VPC next to this one and move what is in it."
  type        = string
  nullable    = false

  validation {
    condition     = can(cidrnetmask(var.cidr_block)) && try(cidrsubnet(var.cidr_block, 0, 0) == var.cidr_block, false)
    error_message = "cidr_block must be the first address of an IPv4 range followed by its prefix length, such as 10.0.0.0/16."
  }

  # Each of the next two only judges the size, so what is not a range is refused once, by the one above.
  validation {
    condition     = try(tonumber(split("/", var.cidr_block)[1]), 16) >= 16 && try(tonumber(split("/", var.cidr_block)[1]), 16) <= 28
    error_message = "cidr_block must be from /16 to /28, the sizes that AWS accepts."
  }

  validation {
    condition     = var.subnet_cidr_blocks != null || try(tonumber(split("/", var.cidr_block)[1]), 16) <= 22 || try(tonumber(split("/", var.cidr_block)[1]), 16) > 28
    error_message = "cidr_block must be /22 or larger, such as 10.0.0.0/22, unless subnet_cidr_blocks says the range of each subnet."
  }
}

variable "availability_zones" {
  description = "Names of the Availability Zones, from two to eight and all of one region, such as `[\"us-east-1a\", \"us-east-1b\"]`. Each one gets a public, a private and an isolated subnet. The order only decides the order of the lists in the outputs. Write the names, instead of reading them from a data source, where a new zone of the region would change the VPC."
  type        = list(string)
  nullable    = false

  validation {
    condition     = alltrue([for zone in var.availability_zones : can(regex("^[a-z]+(-[a-z]+)+-[0-9]+[a-h]$", zone))])
    error_message = "availability_zones[*] must be the name of an Availability Zone, such as us-east-1a. Local Zones and Wavelength Zones are not supported."
  }

  validation {
    condition     = length(var.availability_zones) >= 2 && length(distinct(var.availability_zones)) == length(var.availability_zones)
    error_message = "availability_zones must have at least two zones, with no repetition."
  }

  validation {
    condition     = length(distinct([for zone in compact(var.availability_zones) : replace(zone, "/[a-z]$/", "")])) <= 1
    error_message = "availability_zones must be all of the same region, such as us-east-1a and us-east-1b."
  }
}

variable "subnet_cidr_blocks" {
  description = <<-EOT
    Range of each subnet, written, to follow a plan of addresses that already exists, or null for the module to divide `cidr_block`. It is all or nothing: each of the three maps has one range for each zone of `availability_zones`, by the name of the zone. A range outside of `cidr_block`, or one that overlaps another, is only refused by AWS, in the apply. Changing a range recreates the subnet, which fails while there is something in it.

    - `public`: Range of each public subnet, such as `{ "us-east-1a" = "10.0.0.0/24" }`.
    - `private`: Range of each private subnet.
    - `isolated`: Range of each isolated subnet.
  EOT
  type = object({
    public   = map(string)
    private  = map(string)
    isolated = map(string)
  })
  default = null

  validation {
    condition = var.subnet_cidr_blocks == null ? true : alltrue([
      for ranges in [var.subnet_cidr_blocks.public, var.subnet_cidr_blocks.private, var.subnet_cidr_blocks.isolated] :
      try(toset(keys(ranges)) == toset(var.availability_zones), false)
    ])
    error_message = "subnet_cidr_blocks must have, in each of public, private and isolated, one range for each zone of availability_zones, and no other."
  }

  validation {
    condition = var.subnet_cidr_blocks == null ? true : alltrue(flatten([
      for ranges in [var.subnet_cidr_blocks.public, var.subnet_cidr_blocks.private, var.subnet_cidr_blocks.isolated] :
      [for range in try(values(ranges), []) : can(cidrnetmask(range))]
    ]))
    error_message = "subnet_cidr_blocks.public, subnet_cidr_blocks.private and subnet_cidr_blocks.isolated must only have IPv4 ranges, such as 10.0.0.0/24."
  }
}

variable "nat_gateways" {
  description = <<-EOT
    NAT gateways, by the name of the zone, for what has no public IP in the private subnets to reach the internet. None by default. A zone without one of its own uses the one of the first zone that has it, in alphabetical order, so one entry, such as `{ "us-east-1a" = {} }`, serves every zone, and data that crosses zones is charged. Each NAT gateway is charged by the hour and by the GB, even when idle: about US$ 37 a month in `us-east-1` and US$ 72 in `sa-east-1`, plus the GB (https://aws.amazon.com/vpc/pricing/, December 2026). Taking one out cuts the way out of its zones for one or two minutes.

    - `elastic_ip`: Elastic IP of yours for this NAT gateway, so that its address stays in the list of a partner even if the VPC is created again. Without it, the module allocates one.
    - `elastic_ip.allocation_id`: Allocation ID of the Elastic IP, such as `eipalloc-0123456789abcdef0`.
  EOT
  type = map(object({
    elastic_ip = optional(object({
      allocation_id = string
    }))
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for zone in keys(var.nat_gateways) : contains(var.availability_zones, zone)])
    error_message = "nat_gateways must only have zones of availability_zones as keys."
  }

  validation {
    condition = alltrue([
      for nat in values(var.nat_gateways) : nat.elastic_ip == null ? true : can(regex("^eipalloc-[0-9a-f]+$", nat.elastic_ip.allocation_id))
    ])
    error_message = "nat_gateways[*].elastic_ip.allocation_id must be the allocation ID of an Elastic IP, such as eipalloc-0123456789abcdef0, and not the address."
  }
}

variable "gateway_endpoints" {
  description = "Free endpoints of S3 and DynamoDB, by the name of the service, in the route tables of the public and private subnets, so the traffic to them stays inside of AWS and pays no NAT gateway, such as the layers of an image of ECR, which come from S3. Both are on by default, and `{}` turns them off. Turning one on in a VPC in use drops the connections that are open with the service and changes the source address that it sees. To reach one from the isolated subnets, associate it outside of the module, with `aws_vpc_endpoint_route_table_association`, `gateway_endpoint_ids` and `isolated_route_table_id`. A policy for one is written outside of the module too, with `aws_vpc_endpoint_policy`."
  type        = map(object({}))
  default     = { s3 = {}, dynamodb = {} }
  nullable    = false

  validation {
    condition     = alltrue([for service in keys(var.gateway_endpoints) : contains(["s3", "dynamodb"], service)])
    error_message = "gateway_endpoints only accepts s3 and dynamodb. Any other service goes in interface_endpoints."
  }
}

variable "interface_endpoints" {
  description = <<-EOT
    Paid endpoints of other AWS services, in the private subnets, by the short name of the service, such as `{ secretsmanager = {} }`. They answer by the usual name of the service, so nothing changes in who calls it, and they take HTTPS only from the range of the VPC. None by default. Each one is charged by the hour in each zone and by the GB, even when idle: about US$ 7 a month in each zone in `us-east-1` and US$ 15 in `sa-east-1`, plus the GB (https://aws.amazon.com/privatelink/pricing/, December 2026). An ECS service with endpoints alone, without a NAT gateway, costs more: the two of ECR, the logs and the secrets in two zones add up to about US$ 58 a month in `us-east-1`. A VPC takes only one endpoint of each service with its usual name, so it belongs to the VPC and not to an application.

    With `execute-api`, nothing in the VPC reaches a public API of API Gateway by the address that AWS gives it, `<id>.execute-api.<region>.amazonaws.com`, because the private DNS of the endpoint answers for those names too. The custom domain name of a public API keeps working (https://docs.aws.amazon.com/apigateway/latest/developerguide/apigateway-private-api-create.html).

    - `service_name`: Whole name of the service, for one that does not follow `com.amazonaws.<region>.<key>`, such as `aws.sagemaker.us-east-1.notebook`.
    - `availability_zones`: Zones of `availability_zones` where the endpoint has an address, to pay for fewer. All of them by default.
  EOT
  type = map(object({
    service_name       = optional(string)
    availability_zones = optional(list(string))
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for service in keys(var.interface_endpoints) : !contains(["s3", "dynamodb"], service)])
    error_message = "interface_endpoints does not accept s3 and dynamodb, which are free in gateway_endpoints."
  }

  validation {
    condition = alltrue([
      for endpoint in values(var.interface_endpoints) :
      endpoint.availability_zones == null ? true : (
        length(endpoint.availability_zones) >= 1 && alltrue([for zone in endpoint.availability_zones : contains(var.availability_zones, zone)])
      )
    ])
    error_message = "interface_endpoints[*].availability_zones must have at least one zone, and only zones of availability_zones."
  }
}

variable "flow_log" {
  description = <<-EOT
    Flow log of the VPC, which records the connections of everything in it, or null for none, the default. `{}` records every connection in a log group that the module creates, `/aws/vpc/<name>`, for 30 days, with the role that writes in it. CloudWatch charges for each GB, US$ 0.55 in `ca-central-1`, and a bucket takes it for half of that (https://aws.amazon.com/cloudwatch/pricing/, December 2026). Changing almost any attribute creates the flow log again, without losing what is already recorded. Turning it off, moving it to a bucket or changing `name` deletes the log group of the module, with its records.

    - `traffic_type`: Connections to record: `ALL`, the default, `ACCEPT` or `REJECT`, for only what a security group or a network ACL refused.
    - `retention_in_days`: Days that the log group keeps the records, 30 by default, or 0 to keep them forever. Only for CloudWatch.
    - `kms_key_arn`: ARN of a KMS key that encrypts the log group, whose key policy must let CloudWatch Logs use it. Only for CloudWatch.
    - `permissions_boundary_arn`: ARN of the permissions boundary of the role. Only for CloudWatch.
    - `s3`: Bucket that takes the records instead of CloudWatch. The module creates no role and no policy: the policy of the bucket must already let `delivery.logs.amazonaws.com` write in it. Without that, AWS writes a policy of its own in place of the one of the bucket. The `s3-bucket` module writes it with `log_delivery = { sources = ["vpc_flow_logs"] }`, and its `ready.arn`, given as `bucket_arn`, waits for it. With a bucket of another kind, write its ARN with the name taken from the `bucket` of its `aws_s3_bucket_policy`, so the flow log waits for the policy. A `depends_on` on this module would also do, but it leaves the zone warning for the apply. The bucket decides how long the records stay.
    - `s3.bucket_arn`: ARN of the bucket.
    - `s3.prefix`: Folder of the bucket where the records go, such as `network`. The root by default.
  EOT
  type = object({
    traffic_type = optional(string, "ALL")
    # Without a default, to tell who asks for a time from who does not, and refuse it along with s3.
    retention_in_days        = optional(number)
    kms_key_arn              = optional(string)
    permissions_boundary_arn = optional(string)
    s3 = optional(object({
      bucket_arn = string
      prefix     = optional(string)
    }))
  })
  default = null

  validation {
    condition     = var.flow_log == null ? true : contains(["ALL", "ACCEPT", "REJECT"], var.flow_log.traffic_type)
    error_message = "flow_log.traffic_type must be ALL, ACCEPT or REJECT."
  }

  validation {
    condition = var.flow_log == null ? true : var.flow_log.retention_in_days == null ? true : contains(
      [0, 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653],
      var.flow_log.retention_in_days
    )
    error_message = "flow_log.retention_in_days must be 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288 or 3653, or 0 to keep the log forever."
  }

  validation {
    condition = var.flow_log == null ? true : var.flow_log.kms_key_arn == null ? true : (
      can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.flow_log.kms_key_arn))
    )
    error_message = "flow_log.kms_key_arn must be the ARN of a KMS key, and not of an alias, such as arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555."
  }

  validation {
    condition = var.flow_log == null ? true : var.flow_log.permissions_boundary_arn == null ? true : (
      can(regex("^arn:[a-z-]+:iam::(aws|[0-9]{12}):policy/.+$", var.flow_log.permissions_boundary_arn))
    )
    error_message = "flow_log.permissions_boundary_arn must be the ARN of an IAM policy, such as arn:aws:iam::123456789012:policy/boundary."
  }

  validation {
    condition = var.flow_log == null ? true : var.flow_log.s3 == null ? true : (
      can(regex("^arn:aws[a-z-]*:s3:::[^/]+$", var.flow_log.s3.bucket_arn))
    )
    error_message = "flow_log.s3.bucket_arn must be the ARN of a bucket, such as arn:aws:s3:::logs, with nothing after its name. A folder goes in flow_log.s3.prefix."
  }

  validation {
    condition     = var.flow_log == null ? true : var.flow_log.s3 == null ? true : try(!can(regex("^/|/$|(^|/)AWSLogs(/|$)", var.flow_log.s3.prefix)), true)
    error_message = "flow_log.s3.prefix must not start or end with a slash, nor have a folder named AWSLogs, which AWS reserves."
  }

  validation {
    condition = var.flow_log == null ? true : var.flow_log.s3 == null ? true : (
      var.flow_log.retention_in_days == null && var.flow_log.kms_key_arn == null && var.flow_log.permissions_boundary_arn == null
    )
    error_message = "flow_log.retention_in_days, flow_log.kms_key_arn and flow_log.permissions_boundary_arn are only for CloudWatch, and cannot be set with flow_log.s3."
  }

  validation {
    condition     = var.flow_log == null ? true : var.flow_log.s3 != null || length(var.name) <= 55
    error_message = "name must have at most 55 characters with flow_log in CloudWatch, because the role that writes the log is named <name>-flow-log."
  }
}

variable "tags" {
  description = "Tags of everything the module creates. A `Name` tag given here is ignored, because the module sets its own."
  type        = map(string)
  default     = {}
  nullable    = false
}
