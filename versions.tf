terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first release that writes several log deliveries at once without a conflict.
      version = ">= 6.52"
    }
  }
}
