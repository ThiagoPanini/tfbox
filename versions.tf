terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first release that changes the type of a record without deleting it first.
      version = ">= 6.53.0"
    }
  }
}
