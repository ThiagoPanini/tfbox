terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first release that compares code_sha256 with the deployed code.
      version = ">= 6.27"
    }
    archive = {
      source = "hashicorp/archive"
      # The first release that accepts glob patterns in excludes.
      version = ">= 2.5"
    }
  }
}
