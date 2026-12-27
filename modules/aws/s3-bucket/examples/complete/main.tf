data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  # What ends a name that nobody outside this account can take.
  account_suffix = "${data.aws_caller_identity.current.account_id}-${data.aws_region.current.region}-an"
  bucket_name    = "${var.name_prefix}complete-${local.account_suffix}"
}

module "complete" {
  source = "../../"

  name = local.bucket_name

  # Only because nothing in this bucket is worth keeping.
  force_destroy = true

  versioning = {
    noncurrent_retention_days = 90
  }
  incomplete_upload_retention_days = 3

  lifecycle_rules = {
    archive = {
      prefix            = "backups/"
      tags              = { period = "month", team = "photos" }
      larger_than_bytes = 131072
      transitions       = { STANDARD_IA = 0, GLACIER_IR = 30, DEEP_ARCHIVE = 180 }
      expire_after_days = 730
    }

    exports = {
      prefix            = "exports/"
      expire_after_days = 30
    }

    large = {
      larger_than_bytes = 10737418240
      expire_after_days = 180
    }

    old-versions = {
      all_objects = true
      noncurrent_versions = {
        transitions       = { ONEZONE_IA = 1, GLACIER = 31 }
        expire_after_days = 60
      }
    }

    previews = {
      tags              = { kind = "preview", state = "draft" }
      expire_after_days = 30
    }

    small = {
      smaller_than_bytes = 1024
      expire_after_days  = 365
    }

    videos = {
      larger_than_bytes  = 1048576
      smaller_than_bytes = 1073741824
      expire_after_days  = 365
    }

    # Kept in the code, and off for now.
    weekly = {
      enabled           = false
      tags              = { keep = "week" }
      expire_after_days = 7
    }
  }

  access_policies = {
    # From a file that serves any bucket. The ones of a single bucket can go straight in the attribute file.
    old_links = { json = templatefile("${path.module}/policies/old-links.json", { bucket_arn = module.complete.arn }) }

    # For another account, use its ID.
    partner = {
      json = jsonencode({
        Version = "2012-10-17"
        Statement = [{
          Sid       = "PartnerReadsReports"
          Effect    = "Allow"
          Principal = { AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root" }
          Action    = "s3:GetObject"
          Resource  = "${module.complete.arn}/reports/*"
        }]
      })
    }
  }

  # A site that uploads straight from the browser and reads the checksum that S3 answers.
  cors_rules = {
    uploads = {
      allowed_origins = ["https://app.example.com"]
      allowed_methods = ["PUT", "POST"]
      allowed_headers = ["Content-Type"]
      expose_headers  = ["ETag"]
      max_age_seconds = 600
    }
    downloads = { allowed_origins = ["*"], allowed_methods = ["GET", "HEAD"] }
  }

  # From ready, which waits for the policy that lets S3 write in it.
  logs = {
    bucket = module.logs.ready.name
    prefix = "s3/complete/"
  }

  # Everything goes to the other bucket within 15 minutes. The reports go in a cheaper class, by the
  # second rule, whose name comes last.
  replication = {
    role_arn = aws_iam_role.replication.arn
    rules = {
      all     = { bucket_arn = module.replica.ready.arn, time_control = true, delete_markers = true }
      reports = { bucket_arn = module.replica.ready.arn, prefix = "reports/", storage_class = "STANDARD_IA" }
    }
  }

  transfer_acceleration = true
  request_metrics = {
    EntireBucket = {}
    reports      = { prefix = "reports/", tags = { period = "month" } }
  }

  tags = {
    example = "complete"
  }
}

# Takes the logs of any service of this account.
module "logs" {
  source = "../../"

  name       = "${var.name_prefix}logs-${local.account_suffix}"
  versioning = { enabled = false }

  log_delivery = {
    sources = [
      "application_load_balancer",
      "network_load_balancer",
      "cloudfront",
      "vpc_flow_logs",
      "cloudtrail",
      "s3_server_access",
    ]
  }

  lifecycle_rules = {
    expire = { all_objects = true, expire_after_days = 90 }
  }
}

# Takes the copies. Its name is an ordinary one, which any account could have taken first.
module "replica" {
  source = "../../"

  name = "${var.name_prefix}replica"

  # Forever for the rule of the module, because the one below keeps some versions for longer.
  versioning = { noncurrent_retention_days = 0 }

  lifecycle_rules = {
    # From the first day, S3 finds the cheapest class for each object.
    tiering = {
      all_objects = true
      transitions = { INTELLIGENT_TIERING = 0 }
      noncurrent_versions = {
        expire_after_days = 60
        keep_newest       = 5
      }
    }
  }
}

# Not even who can delete its objects deletes one before its time.
module "locked" {
  source = "../../"

  name = "${var.name_prefix}locked-${local.account_suffix}"

  object_lock = { days = 1 }
}

# What S3 needs to copy the objects.

resource "aws_iam_role" "replication" {
  name                 = "${var.name_prefix}complete-replication"
  permissions_boundary = var.permissions_boundary_arn

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "s3.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "replication" {
  name = "${var.name_prefix}complete-replication"
  role = aws_iam_role.replication.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetReplicationConfiguration", "s3:ListBucket"]
        Resource = module.complete.arn
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObjectVersionForReplication",
          "s3:GetObjectVersionAcl",
          "s3:GetObjectVersionTagging",
        ]
        Resource = "${module.complete.arn}/*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:ReplicateObject", "s3:ReplicateDelete", "s3:ReplicateTags"]
        Resource = "${module.replica.arn}/*"
      },
    ]
  })
}

# The notifications of new and of deleted objects.

resource "aws_lambda_permission" "thumbnails" {
  statement_id   = "${local.bucket_name}-thumbnails"
  function_name  = aws_lambda_function.thumbnails.function_name
  action         = "lambda:InvokeFunction"
  principal      = "s3.amazonaws.com"
  source_arn     = module.complete.arn
  source_account = data.aws_caller_identity.current.account_id
}

resource "aws_s3_bucket_notification" "complete" {
  bucket      = module.complete.name
  eventbridge = true

  lambda_function {
    id                  = "thumbnails"
    lambda_function_arn = aws_lambda_function.thumbnails.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "images/"
  }

  queue {
    id            = "imports"
    queue_arn     = aws_sqs_queue.this["jobs"].arn
    events        = ["s3:ObjectCreated:*"]
    filter_prefix = "imports/"
    filter_suffix = ".csv"
  }

  queue {
    id        = "removals"
    queue_arn = aws_sqs_queue.this["audit"].arn
    events    = ["s3:ObjectRemoved:*"]
  }

  topic {
    id            = "reports"
    topic_arn     = aws_sns_topic.reports.arn
    events        = ["s3:ObjectCreated:*"]
    filter_prefix = "reports/"
  }

  # S3 sends a test message to each destination when the notifications are written.
  depends_on = [
    aws_lambda_permission.thumbnails,
    aws_sqs_queue_policy.this,
    aws_sns_topic_policy.reports,
  ]
}

data "archive_file" "thumbnails" {
  type             = "zip"
  source_dir       = "${path.module}/src"
  output_path      = "${path.module}/.terraform/thumbnails.zip"
  output_file_mode = "0644"
}

resource "aws_lambda_function" "thumbnails" {
  function_name    = "${var.name_prefix}complete"
  filename         = data.archive_file.thumbnails.output_path
  source_code_hash = data.archive_file.thumbnails.output_base64sha256
  runtime          = "python3.14"
  handler          = "main.handler"
  role             = aws_iam_role.thumbnails.arn
}

resource "aws_iam_role" "thumbnails" {
  name                 = "${var.name_prefix}complete-thumbnails"
  permissions_boundary = var.permissions_boundary_arn

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_sqs_queue" "this" {
  for_each = toset(["audit", "jobs"])

  name                    = "${var.name_prefix}complete-${each.key}"
  sqs_managed_sse_enabled = true
}

resource "aws_sqs_queue_policy" "this" {
  for_each = aws_sqs_queue.this

  queue_url = each.value.url
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "s3.amazonaws.com" }
      Action    = "sqs:SendMessage"
      Resource  = each.value.arn
      # From the name, and not from the module, which waits for this policy.
      Condition = { ArnEquals = { "aws:SourceArn" = "arn:aws:s3:::${local.bucket_name}" } }
    }]
  })
}

# trivy:ignore:AWS-0095 -- S3 cannot use the key that AWS manages for SNS, and a key of ours would have to exist beforehand
resource "aws_sns_topic" "reports" {
  name = "${var.name_prefix}complete-reports"
}

resource "aws_sns_topic_policy" "reports" {
  arn = aws_sns_topic.reports.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "s3.amazonaws.com" }
      Action    = "sns:Publish"
      Resource  = aws_sns_topic.reports.arn
      Condition = { ArnEquals = { "aws:SourceArn" = "arn:aws:s3:::${local.bucket_name}" } }
    }]
  })
}
