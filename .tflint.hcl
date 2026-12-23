tflint {
  required_version = ">= 0.66.0"
}

config {
  call_module_type = "none"
}

plugin "terraform" {
  enabled = true
  preset  = "all"
}

plugin "aws" {
  enabled   = true
  version   = "0.50.0"
  source    = "github.com/terraform-linters/tflint-ruleset-aws"
  signature = "attestation"
}

# It rejects the /** ... */ opening comment that terraform-docs publishes.
# check:structure keeps the rest of the rule: only # comments elsewhere.
rule "terraform_comment_syntax" {
  enabled = false
}
