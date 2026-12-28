terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first release that replaces a secret version without leaving its labels behind.
      version = ">= 6.50"
    }
    random = {
      source = "hashicorp/random"
      # The first release with an ephemeral password.
      version = ">= 3.7"
    }
  }
}
