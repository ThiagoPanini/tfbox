terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first one that waits for the API to be available.
      version = ">= 6.58.0"
    }
  }
}
