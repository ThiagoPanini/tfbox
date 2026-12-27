# Without it, the test does not hand the mocked provider to the two modules.
terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}
