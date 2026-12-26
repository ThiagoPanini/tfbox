terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The first release that logs in to ECR without writing the token to the state.
      version = ">= 6.22"
    }
  }
}
