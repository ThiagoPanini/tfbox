locals {
  # A list for each statement, empty when it is off: the statements do not have the same type.
  module_statements = flatten([
    [for on in [var.require_tls] : {
      Sid       = "RequireTls"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.this.arn, "${aws_s3_bucket.this.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    } if on],
  ])

  # The statements of each document, where Statement may be a list or a single object. They are not
  # added up by aws_iam_policy_document, which drops in silence a condition whose value is a number:
  # a Deny with only that condition would refuse every request.
  document_statements = [
    for policy in var.access_policies : flatten([jsondecode(policy.file == null ? policy.json : file(policy.file)).Statement])
  ]

  policy = jsonencode({ Version = "2012-10-17", Statement = flatten([local.module_statements, local.document_statements]) })

  # Of the module and of each document, apart, so that a document that is only known at the apply does
  # not hide what the others repeat.
  policy_sids = [
    for statements in concat([local.module_statements], local.document_statements) : [for statement in statements : statement.Sid if try(length(statement.Sid) > 0, false)]
  ]
}

# Not the policy argument of the bucket, which would turn a policy that names the bucket into a cycle.
resource "aws_s3_bucket_policy" "this" {
  count = var.require_tls || length(var.access_policies) > 0 ? 1 : 0

  bucket = aws_s3_bucket.this.bucket
  policy = local.policy

  lifecycle {
    precondition {
      condition = !anytrue(flatten([
        for i, sids in local.policy_sids : [
          length(distinct(sids)) != length(sids),
          [for other in slice(local.policy_sids, 0, i) : anytrue([for sid in sids : contains(other, sid)])],
        ]
      ]))
      error_message = "access_policies must not repeat a Sid, not even one of the module, such as RequireTls. Each Sid must be the only one in the whole policy of the bucket."
    }

    precondition {
      condition     = length(local.policy) <= 20480
      error_message = "access_policies must leave the policy of the bucket with at most 20 KB, counting the statements of the module."
    }
  }

  # AWS checks a policy against the block of public access when it is written.
  depends_on = [aws_s3_bucket_public_access_block.this]
}
