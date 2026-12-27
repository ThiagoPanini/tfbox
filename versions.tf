terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first release that changes a bucket with replication, even a tag of it, without failing.
      version = ">= 6.46"
    }
  }
}
