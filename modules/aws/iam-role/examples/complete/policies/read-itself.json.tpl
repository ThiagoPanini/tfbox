{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["iam:GetRole", "iam:ListRoleTags"],
      "Resource": "${role_arn}"
    }
  ]
}
