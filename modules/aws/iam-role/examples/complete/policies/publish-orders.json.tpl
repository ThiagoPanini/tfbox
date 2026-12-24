{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "sns:Publish",
      "Resource": "${topic_arn}",
      "Condition": {
        "StringEquals": { "aws:ResourceTag/team": "$${aws:PrincipalTag/team}" }
      }
    }
  ]
}
