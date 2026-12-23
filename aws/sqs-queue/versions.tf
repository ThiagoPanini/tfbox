terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first release that accepts messages of up to 1 MiB.
      version = ">= 6.8"
    }
  }
}
