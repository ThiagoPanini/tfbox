terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first release that reads the rules of a managed rule group, which the module needs for
      # their labels.
      version = ">= 6.29"
    }
  }
}
