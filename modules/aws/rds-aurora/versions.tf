terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first release where a minor version that AWS upgraded does not break the next apply
      # (hashicorp/terraform-provider-aws#48936).
      version = ">= 6.59"
    }
    random = {
      source = "hashicorp/random"
      # The first release with an ephemeral password.
      version = ">= 3.7"
    }
  }
}
