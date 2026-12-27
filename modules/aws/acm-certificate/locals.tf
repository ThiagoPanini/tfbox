locals {
  # A domain and its wildcard are proven by the same record. The keys come from the variables,
  # because the records of a new certificate are only known in the apply.
  domains = toset([for name in setunion([var.domain_name], var.subject_alternative_names) : trimprefix(name, "*.")])

  validation_records = {
    for domain in local.domains : domain => [
      for option in aws_acm_certificate.this.domain_validation_options : option
      if trimprefix(option.domain_name, "*.") == domain
    ][0]
  }
}
