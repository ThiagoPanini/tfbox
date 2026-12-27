mock_provider "aws" {
  # The permission of a function names the bucket.
  mock_resource "aws_s3_bucket" {
    defaults        = { arn = "arn:aws:s3:::photos" }
    override_during = plan
  }
}

variables {
  name = "photos"
}

run "notifies_nobody_by_default" {
  command = plan

  assert {
    condition     = length(aws_s3_bucket_notification.this) == 0 && length(aws_lambda_permission.notification) == 0
    error_message = "Without notifications and without EventBridge, the module must not own the configuration of the bucket."
  }
}

run "takes_a_null_as_nobody" {
  command = plan

  variables {
    notifications = null
    eventbridge   = null
  }

  assert {
    condition     = length(aws_s3_bucket_notification.this) == 0
    error_message = "A null must mean the default of the module."
  }
}

run "calls_a_function_for_each_new_object" {
  command = plan

  variables {
    notifications = {
      thumbnail = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:thumbnail" } }
    }
  }

  assert {
    condition = (
      aws_s3_bucket_notification.this[0].lambda_function[0].id == "thumbnail" &&
      aws_s3_bucket_notification.this[0].lambda_function[0].lambda_function_arn == "arn:aws:lambda:ca-central-1:123456789012:function:thumbnail" &&
      aws_s3_bucket_notification.this[0].lambda_function[0].events == toset(["s3:ObjectCreated:*"]) &&
      aws_s3_bucket_notification.this[0].lambda_function[0].filter_prefix == "" &&
      aws_s3_bucket_notification.this[0].lambda_function[0].filter_suffix == ""
    )
    error_message = "Every new object must call the function."
  }

  assert {
    condition = (
      aws_lambda_permission.notification["thumbnail"].statement_id == "photos-thumbnail" &&
      aws_lambda_permission.notification["thumbnail"].action == "lambda:InvokeFunction" &&
      aws_lambda_permission.notification["thumbnail"].principal == "s3.amazonaws.com" &&
      aws_lambda_permission.notification["thumbnail"].source_arn == "arn:aws:s3:::photos" &&
      aws_lambda_permission.notification["thumbnail"].source_account == "123456789012"
    )
    error_message = "S3 must only call the function for this bucket, in the account of the function."
  }

  assert {
    condition = (
      aws_lambda_permission.notification["thumbnail"].function_name == "arn:aws:lambda:ca-central-1:123456789012:function:thumbnail" &&
      aws_lambda_permission.notification["thumbnail"].qualifier == null
    )
    error_message = "Without an alias, the permission must be of the function itself."
  }

  assert {
    condition     = !aws_s3_bucket_notification.this[0].eventbridge
    error_message = "EventBridge charges for each event, and must be off by default."
  }
}

# In one piece, the ARN of an alias would replace the permission in every apply.
run "gives_the_permission_on_the_alias" {
  command = plan

  variables {
    notifications = {
      thumbnail = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:thumbnail:live" } }
    }
  }

  assert {
    condition = (
      aws_lambda_permission.notification["thumbnail"].function_name == "arn:aws:lambda:ca-central-1:123456789012:function:thumbnail" &&
      aws_lambda_permission.notification["thumbnail"].qualifier == "live"
    )
    error_message = "The permission must have the function and the alias apart."
  }

  assert {
    condition     = aws_s3_bucket_notification.this[0].lambda_function[0].lambda_function_arn == "arn:aws:lambda:ca-central-1:123456789012:function:thumbnail:live"
    error_message = "S3 must call the alias."
  }
}

# Out of the real apply: it is for a function of another account, which the test role does not reach
# (security boundary).
run "gives_no_permission_on_request" {
  command = plan

  variables {
    notifications = {
      scan = {
        lambda            = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:scan" }
        lambda_permission = false
      }
    }
  }

  assert {
    condition     = length(aws_lambda_permission.notification) == 0 && length(aws_s3_bucket_notification.this[0].lambda_function) == 1
    error_message = "The function of another account must be called, with the permission left to that account."
  }
}

# Lambda does not take a dot in the ID of a permission.
run "names_the_permission_of_a_bucket_with_dots" {
  command = plan

  variables {
    name = "photos.example.com"
    notifications = {
      thumbnail = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:thumbnail" } }
    }
  }

  assert {
    condition     = aws_lambda_permission.notification["thumbnail"].statement_id == "photos_example_com-thumbnail"
    error_message = "The dots of the name must become underscores in the ID of the permission."
  }
}

run "sends_messages_to_queues_and_topics" {
  command = plan

  variables {
    notifications = {
      imports  = { prefix = "imports/", suffix = ".csv", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      removals = { events = ["s3:ObjectRemoved:*", "s3:LifecycleExpiration:*"], queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:audit" } }
      reports  = { prefix = "reports/", topic = { arn = "arn:aws:sns:ca-central-1:123456789012:reports" } }
    }
  }

  assert {
    condition = (
      join(" ", aws_s3_bucket_notification.this[0].queue[*].id) == "imports removals" &&
      aws_s3_bucket_notification.this[0].queue[0].queue_arn == "arn:aws:sqs:ca-central-1:123456789012:jobs" &&
      aws_s3_bucket_notification.this[0].queue[0].filter_prefix == "imports/" &&
      aws_s3_bucket_notification.this[0].queue[0].filter_suffix == ".csv" &&
      aws_s3_bucket_notification.this[0].queue[1].events == toset(["s3:ObjectRemoved:*", "s3:LifecycleExpiration:*"])
    )
    error_message = "Each queue must receive its events, of its objects."
  }

  assert {
    condition = (
      aws_s3_bucket_notification.this[0].topic[0].id == "reports" &&
      aws_s3_bucket_notification.this[0].topic[0].topic_arn == "arn:aws:sns:ca-central-1:123456789012:reports" &&
      aws_s3_bucket_notification.this[0].topic[0].filter_prefix == "reports/"
    )
    error_message = "The topic must receive the events of its objects."
  }

  assert {
    condition     = length(aws_s3_bucket_notification.this[0].lambda_function) == 0 && length(aws_lambda_permission.notification) == 0
    error_message = "A queue and a topic allow S3 in their own policies."
  }
}

run "sends_every_event_to_eventbridge" {
  command = plan

  variables {
    eventbridge = true
  }

  assert {
    condition     = aws_s3_bucket_notification.this[0].eventbridge
    error_message = "EventBridge must receive the events without any notification."
  }
}

# Each pair is kept apart by one thing only: the prefix, the suffix or the events.
run "accepts_notifications_that_never_take_the_same_event" {
  command = plan

  variables {
    notifications = {
      events-a = { prefix = "a/", events = ["s3:ObjectCreated:Put", "s3:ObjectCreated:Post"], queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      events-b = { prefix = "a/", events = ["s3:ObjectCreated:Copy", "s3:ObjectRemoved:*"], topic = { arn = "arn:aws:sns:ca-central-1:123456789012:reports" } }
      prefix-c = { prefix = "c/", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      suffix-d = { prefix = "d/", suffix = ".jpg", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      suffix-e = { prefix = "d/", suffix = ".png", lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:thumbnail" } }
    }
  }

  assert {
    condition     = length(aws_s3_bucket_notification.this[0].queue) == 3
    error_message = "Notifications that exclude each other must pass."
  }
}

run "refuses_a_notification_without_a_destination" {
  command = plan

  variables {
    notifications = { nobody = { prefix = "a/" } }
  }

  expect_failures = [var.notifications]
}

run "refuses_a_notification_with_two_destinations" {
  command = plan

  variables {
    notifications = { both = { queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" }, topic = { arn = "arn:aws:sns:ca-central-1:123456789012:reports" } } }
  }

  expect_failures = [var.notifications]
}

# It comes from an output or a variable without a value.
run "refuses_a_destination_without_an_arn" {
  command = plan

  variables {
    notifications = { jobs = { queue = { arn = null } } }
  }

  expect_failures = [var.notifications]
}

run "refuses_a_topic_in_the_place_of_a_queue" {
  command = plan

  variables {
    notifications = { jobs = { queue = { arn = "arn:aws:sns:ca-central-1:123456789012:reports" } } }
  }

  expect_failures = [var.notifications]
}

run "refuses_a_fifo_queue" {
  command = plan

  variables {
    notifications = { jobs = { queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs.fifo" } } }
  }

  expect_failures = [var.notifications]
}

run "refuses_a_fifo_topic" {
  command = plan

  variables {
    notifications = { news = { topic = { arn = "arn:aws:sns:ca-central-1:123456789012:news.fifo" } } }
  }

  expect_failures = [var.notifications]
}

run "refuses_an_event_out_of_the_format_of_s3" {
  command = plan

  variables {
    notifications = { jobs = { events = ["ObjectCreated:*"], queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } } }
  }

  expect_failures = [var.notifications]
}

run "refuses_a_notification_without_events" {
  command = plan

  variables {
    notifications = { jobs = { events = [], queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } } }
  }

  expect_failures = [var.notifications]
}

run "refuses_a_wildcard_in_the_prefix" {
  command = plan

  variables {
    notifications = { jobs = { prefix = "imports/*", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } } }
  }

  expect_failures = [var.notifications]
}

run "refuses_a_wildcard_in_the_suffix" {
  command = plan

  variables {
    notifications = { jobs = { suffix = "*.csv", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } } }
  }

  expect_failures = [var.notifications]
}

run "refuses_a_space_in_the_prefix" {
  command = plan

  variables {
    notifications = { jobs = { prefix = "new imports/", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } } }
  }

  expect_failures = [var.notifications]
}

run "refuses_the_latest_version_of_a_function" {
  command = plan

  variables {
    notifications = { thumbnail = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:thumbnail:$LATEST" } } }
  }

  expect_failures = [var.notifications]
}

run "refuses_a_name_with_a_space" {
  command = plan

  variables {
    notifications = { "new jobs" = { queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } } }
  }

  expect_failures = [var.notifications]
}

run "refuses_a_name_of_37_characters" {
  command = plan

  variables {
    notifications = { "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" = { queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } } }
  }

  expect_failures = [var.notifications]
}

run "refuses_a_prefix_inside_another" {
  command = plan

  variables {
    notifications = {
      all = { prefix = "imports/", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      csv = { prefix = "imports/2026/", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:audit" } }
    }
  }

  expect_failures = [var.notifications]
}

run "refuses_a_suffix_inside_another" {
  command = plan

  variables {
    notifications = {
      gz  = { suffix = ".gz", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      tar = { suffix = ".tar.gz", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:audit" } }
    }
  }

  expect_failures = [var.notifications]
}

run "refuses_an_event_inside_another" {
  command = plan

  variables {
    notifications = {
      any = { queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      put = { events = ["s3:ObjectCreated:Put"], topic = { arn = "arn:aws:sns:ca-central-1:123456789012:reports" } }
    }
  }

  expect_failures = [var.notifications]
}

run "refuses_an_event_inside_another_in_a_longer_prefix" {
  command = plan

  variables {
    notifications = {
      one = { prefix = "images/", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      two = { prefix = "images/raw/", events = ["s3:ObjectCreated:Put"], queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:audit" } }
    }
  }

  expect_failures = [var.notifications]
}

run "refuses_an_event_inside_another_in_a_shorter_prefix" {
  command = plan

  variables {
    notifications = {
      one = { prefix = "images/", events = ["s3:ObjectCreated:Put"], queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      two = { prefix = "images/raw/", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:audit" } }
    }
  }

  expect_failures = [var.notifications]
}

run "refuses_an_event_inside_another_in_a_longer_suffix" {
  command = plan

  variables {
    notifications = {
      one = { suffix = ".jpg", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      two = { suffix = "-small.jpg", events = ["s3:ObjectCreated:Put"], queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:audit" } }
    }
  }

  expect_failures = [var.notifications]
}

run "refuses_an_event_inside_another_in_a_shorter_suffix" {
  command = plan

  variables {
    notifications = {
      one = { suffix = ".jpg", events = ["s3:ObjectCreated:Put"], queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      two = { suffix = "-small.jpg", queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:audit" } }
    }
  }

  expect_failures = [var.notifications]
}

run "refuses_the_same_event_twice" {
  command = plan

  variables {
    notifications = {
      one = { events = ["s3:ObjectCreated:Put"], queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      two = { events = ["s3:ObjectCreated:Put", "s3:ObjectCreated:Copy"], lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:thumbnail" } }
    }
  }

  expect_failures = [var.notifications]
}

run "takes_two_events_where_one_name_starts_the_other" {
  command = plan

  variables {
    notifications = {
      one = { events = ["s3:ObjectRemoved:Delete"], queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:jobs" } }
      two = { events = ["s3:ObjectRemoved:DeleteMarkerCreated"], queue = { arn = "arn:aws:sqs:ca-central-1:123456789012:audit" } }
    }
  }

  assert {
    condition     = length(aws_s3_bucket_notification.this[0].queue) == 2
    error_message = "Only an event with a wildcard covers the ones that start like it."
  }
}
