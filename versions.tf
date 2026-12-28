terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first release that removes the last replica of a secret.
      version = ">= 6.65"
    }
    random = {
      source = "hashicorp/random"
      # The first release that draws a password without keeping it in the state.
      version = ">= 3.7"
    }
  }
}
