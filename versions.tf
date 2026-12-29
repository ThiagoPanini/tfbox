terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # From 6.24 to 6.40, every plan shows a change that is not there in a zonal NAT gateway.
      version = ">= 6.41"
    }
  }
}
