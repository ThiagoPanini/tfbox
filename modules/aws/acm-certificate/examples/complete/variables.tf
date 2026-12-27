variable "name_prefix" {
  description = "Prefix of every domain of the certificate."
  type        = string
}

variable "zone_name" {
  description = "Domain of a public Route 53 zone that already answers for it on the internet."
  type        = string
}
