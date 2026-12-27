terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first release that tags a key value store.
      version = ">= 6.54"
    }
  }
}
