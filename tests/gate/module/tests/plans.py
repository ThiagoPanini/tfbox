QUEUE = "aws_sqs_queue.this"
CREATED = {
    "id": "https://sqs.ca-central-1.amazonaws.com/123456789012/CASE",
    "url": "https://sqs.ca-central-1.amazonaws.com/123456789012/CASE",
    "arn": "arn:aws:sqs:ca-central-1:123456789012:CASE",
    "name": "CASE",
    "name_prefix": "",
    "region": "ca-central-1",
    "delay_seconds": 0,
    "fifo_queue": False,
    "content_based_deduplication": False,
    "kms_data_key_reuse_period_seconds": 300,
    "kms_master_key_id": "",
    "max_message_size": 262144,
    "message_retention_seconds": 345600,
    "receive_wait_time_seconds": 0,
    "sqs_managed_sse_enabled": True,
    "visibility_timeout_seconds": 30,
    "tags": {},
    "tags_all": {},
}

CASES = {
    "unchanged": case('name = "CASE"', {QUEUE: CREATED}),
    "renamed": case('name = "other"', {QUEUE: CREATED}, {QUEUE: "replace"}),
    "long_name": case(f'name = "{"x" * 77}"', refused="at most 76 characters"),
}
