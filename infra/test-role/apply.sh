#!/usr/bin/env bash
# Creates or updates the tfbox CI test role from template.yaml.
# Meant for AWS CloudShell, run by the maintainer (docs/aws-test-role.md):
#
#   curl -fsSL https://raw.githubusercontent.com/ThiagoPanini/tfbox/feature/improving-modules/infra/test-role/apply.sh | bash
#
# REF=<branch or commit sha> reads the template from another revision:
#
#   curl -fsSL .../apply.sh | REF=main bash
set -euo pipefail
# Without this, a failed lookup inside $(...) would be ignored and the script
# would go on to deploy with a wrong answer.
shopt -s inherit_errexit

REPO="ThiagoPanini/tfbox"
REF="${REF:-feature/improving-modules}"
REGION="sa-east-1"
STACK="tfbox-ci-test-role"
OIDC_HOST="token.actions.githubusercontent.com"
AUDIENCE="sts.amazonaws.com"

export AWS_PAGER=""

cfn() {
  aws cloudformation "$@" --region "$REGION"
}

# Runs an AWS lookup. Prints its output, or nothing when the error says the thing
# looked up is not there. Any other error stops the script.
find_or_nothing() {
  local not_found="$1" out errors="$WORKDIR/lookup.err"
  shift
  if out=$("$@" 2>"$errors"); then
    printf '%s' "$out"
  elif ! grep -qF "$not_found" "$errors"; then
    cat "$errors" >&2
    return 1
  fi
}

stack_status() {
  find_or_nothing "does not exist" \
    cfn describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text
}

# "true" when the template must declare the provider: either this stack already
# owns it, or the account has none.
decide_oidc_provider() {
  local status="$1" provider_arn="$2" owned="" audiences

  if [[ -n $status ]]; then
    owned=$(cfn list-stack-resources --stack-name "$STACK" --output text --query \
      "StackResourceSummaries[?LogicalResourceId=='GitHubOidcProvider' && ResourceStatus!='DELETE_COMPLETE' && ResourceStatus!='DELETE_SKIPPED'].LogicalResourceId")
  fi
  if [[ -n $owned ]]; then
    echo true
    return
  fi

  audiences=$(find_or_nothing "NoSuchEntity" aws iam get-open-id-connect-provider \
    --open-id-connect-provider-arn "$provider_arn" --query 'ClientIDList' --output text)
  if [[ -z $audiences ]]; then
    echo true
    return
  fi

  if [[ " $(tr -s '[:space:]' ' ' <<<"$audiences") " != *" $AUDIENCE "* ]]; then
    echo "Adding audience $AUDIENCE to the existing GitHub OIDC provider." >&2
    aws iam add-client-id-to-open-id-connect-provider \
      --open-id-connect-provider-arn "$provider_arn" --client-id "$AUDIENCE" >&2
  fi
  echo false
}

main() {
  local account status create_provider role_arn

  # Global, not local: the EXIT trap runs after main has returned.
  WORKDIR=$(mktemp -d)
  trap 'rm -rf "$WORKDIR"' EXIT
  curl -fsSL "https://raw.githubusercontent.com/$REPO/$REF/infra/test-role/template.yaml" \
    -o "$WORKDIR/template.yaml"

  account=$(aws sts get-caller-identity --query Account --output text)
  echo "Applying stack $STACK from $REPO@$REF to account $account, region $REGION."

  status=$(stack_status)
  # A stack whose first creation failed cannot be updated, only recreated.
  if [[ $status == "ROLLBACK_COMPLETE" || $status == "REVIEW_IN_PROGRESS" ]]; then
    echo "Deleting stack left in $status by a failed creation."
    cfn delete-stack --stack-name "$STACK"
    cfn wait stack-delete-complete --stack-name "$STACK"
    status=""
  fi

  create_provider=$(decide_oidc_provider "$status" "arn:aws:iam::$account:oidc-provider/$OIDC_HOST")

  if ! cfn deploy \
    --stack-name "$STACK" \
    --template-file "$WORKDIR/template.yaml" \
    --parameter-overrides "CreateOidcProvider=$create_provider" \
    --capabilities CAPABILITY_NAMED_IAM \
    --no-fail-on-empty-changeset; then
    echo "Deploy failed. Failed resources:" >&2
    cfn describe-stack-events --stack-name "$STACK" --output table --query \
      "StackEvents[?contains(ResourceStatus, 'FAILED')].[LogicalResourceId, ResourceStatusReason]" >&2 || true
    exit 1
  fi

  role_arn=$(cfn describe-stacks --stack-name "$STACK" --output text \
    --query "Stacks[0].Outputs[?OutputKey=='RoleArn'].OutputValue")

  cat <<EOF

Test role: $role_arn

Register it as the environment secret, from a terminal outside any agent session:

  gh secret set AWS_TEST_ROLE_ARN --env aws-test --repo $REPO --body '$role_arn'
EOF
}

# Everything runs from here so that a truncated download executes nothing.
main "$@"
