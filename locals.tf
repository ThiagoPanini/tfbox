locals {
  # What comes after the part that the caller chooses in a name of the namespace of the account.
  account_namespace_format = "-[0-9]{12}(-[a-z]+){2,}-[0-9]+-an$"
}
