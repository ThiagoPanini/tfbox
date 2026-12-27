variable "name" {
  description = "Domain or subdomain of the zone, such as `example.com`, in lowercase and without the trailing dot. Changing it would create another zone, which Terraform refuses."
  type        = string
  nullable    = false
}

variable "comment" {
  description = "Comment of the zone, of up to 256 characters."
  type        = string
  default     = "Managed by Terraform"
  nullable    = false
}

variable "records" {
  description = <<-EOT
    Records of the domain. The key is yours and only identifies the item: renaming it deletes the record and creates it again, unless you add a `moved` block.

    - `name`: full name of the record, such as `www.example.com`, or the name of the zone for its root. A wildcard starts with `*.`.
    - `type`: record type, such as `A`, `AAAA`, `CNAME`, `MX`, `TXT`, `CAA` or `NS`. All the values of one name and type go in one item.
    - `ttl`: seconds that resolvers keep the answer, 300 by default. An alias takes none.
    - `values`: values of the record, as Route 53 writes them, such as `10 mail.example.com` for MX and `0 issue "amazon.com"` for CAA. Write each TXT value without quotes and in one piece: the module splits it into strings of 255 characters and quotes them. Give either `values` or `alias`.
    - `alias`: AWS resource that the record points at, in place of `values`. `dns_name` and `zone_id` take the outputs of the same names of the `load-balancer` module, and an `A` record is enough for it, which only has IPv4 addresses. `evaluate_target_health` is false by default. Terraform may create an alias before the item of `records` that it points at: to send `www` to the root, use a `CNAME` record.
  EOT
  type = map(object({
    name   = string
    type   = string
    ttl    = optional(number)
    values = optional(list(string))
    alias = optional(object({
      dns_name               = string
      zone_id                = string
      evaluate_target_health = optional(bool, false)
    }))
  }))
  default  = {}
  nullable = false
}

variable "query_log" {
  description = <<-EOT
    Log of the DNS queries that the zone receives, in CloudWatch Logs, or null to keep none. The module creates the log group `/aws/route53/<name>` in us-east-1, the only region that Route 53 writes to, and the permission for Route 53 to write to it. No provider of us-east-1 is needed.

    - `retention_in_days`: days CloudWatch keeps the log, 30 by default. Set to 0 to keep it forever.
  EOT
  type = object({
    retention_in_days = optional(number, 30)
  })
  default = null
}

variable "tags" {
  description = "Tags of the zone and of the log group of the queries. AWS takes at most 10 tags on a zone, counting the `default_tags` of the provider."
  type        = map(string)
  default     = {}
  nullable    = false
}
