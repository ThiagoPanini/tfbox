terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first release that changes more than 20 attributes of a load balancer in one update.
      version = ">= 6.33"
    }
  }
}
