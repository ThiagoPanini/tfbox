# The exact provider versions the gate and the real apply run with. A provider
# that is not listed here cannot be used by any module.
terraform {
  required_version = ">= 1.15"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.75.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "2.8.1"
    }
    # Only the examples use it, for a self-signed certificate.
    tls = {
      source  = "hashicorp/tls"
      version = "4.4.2"
    }
    random = {
      source  = "hashicorp/random"
      version = "3.9.1"
    }
  }
}
