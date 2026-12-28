#!/usr/bin/env bash
# Creates or updates the tfbox CI test role from template.yaml, and gives API Gateway the
# role of its logs in the region of the tests.
# Run by the agent, with a session the maintainer opened, or by the maintainer in
# AWS CloudShell, pinned to a commit that was read first (docs/aws-test-role.md):
#
#   sha=<sha>; curl -fsSL https://raw.githubusercontent.com/ThiagoPanini/tfbox/$sha/infra/test-role/apply.sh | REF=$sha bash
#
# REF names the revision the template is read from; without it, the only one that is accepted:
# see check_revision.
set -euo pipefail
# Without this, a failed lookup inside $(...) would be ignored and the script
# would go on to deploy with a wrong answer.
shopt -s inherit_errexit

REPO="ThiagoPanini/tfbox"
# Where the stack is registered, not where the tests run: IAM is global and the
# test region is set in template.yaml. A second stack elsewhere would collide with
# the names this one holds.
REGION="sa-east-1"
STACK="tfbox-ci-test-role"
# Where the tests run, and where the default VPC that the template asks for is.
TEST_REGION="ca-central-1"
OIDC_HOST="token.actions.githubusercontent.com"
AUDIENCE="sts.amazonaws.com"

export AWS_PAGER=""

cfn() {
  aws cloudformation "$@" --region "$REGION"
}

# The account has a single role, for the work of every branch. It changes along one line,
# feature/harness while that branch exists and main otherwise: a role read from anywhere
# else would take from the account what another branch needs.
check_revision() {
  local commits="$WORKDIR/commits" line=main tip
  git init --quiet --bare "$commits"
  # Only the commits, without any file.
  git -C "$commits" fetch --quiet --filter=tree:0 "https://github.com/$REPO" "+refs/heads/*:refs/heads/*"
  if git -C "$commits" show-ref --verify --quiet refs/heads/feature/harness; then
    line=feature/harness
  fi
  tip=$(git -C "$commits" rev-parse "refs/heads/$line")
  REF="${REF:-$tip}"
  if [[ $REF != "$tip" ]]; then
    echo "The role is only read from the tip of $line, $tip, and not from $REF. See docs/delivery.md." >&2
    exit 1
  fi
  if ! git -C "$commits" merge-base --is-ancestor refs/heads/main "$tip"; then
    echo "$line lacks commits of main, and the role would lose what they added. Merge main into it first." >&2
    exit 1
  fi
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

# The provider as JSON, or nothing when the account has none. JSON so that a
# provider with an empty audience list is still told apart from a missing one.
find_oidc_provider() {
  find_or_nothing "NoSuchEntity" aws iam get-open-id-connect-provider \
    --open-id-connect-provider-arn "$1" --query 'ClientIDList' --output json
}

# "true" when the template must declare the provider: either this stack already
# owns it, or the account has none.
should_create_oidc_provider() {
  local status="$1" provider_arn="$2" owned="" found=""

  if [[ -n $status ]]; then
    owned=$(cfn list-stack-resources --stack-name "$STACK" --output text --query \
      "StackResourceSummaries[?LogicalResourceId=='GitHubOidcProvider' && ResourceStatus!='DELETE_COMPLETE' && ResourceStatus!='DELETE_SKIPPED'].LogicalResourceId")
  fi
  if [[ -z $owned ]]; then
    # On its own line: inside [[ ]] a failed lookup would read as "no provider".
    found=$(find_oidc_provider "$provider_arn")
  fi
  if [[ -n $owned || -z $found ]]; then
    echo true
  else
    echo false
  fi
}

# The default VPC of the test region, as the template takes it.
default_vpc() {
  local vpc
  vpc=$(aws ec2 describe-vpcs --region "$TEST_REGION" --filters Name=is-default,Values=true \
    --query 'Vpcs[0].VpcId' --output text)
  if [[ $vpc != vpc-* ]]; then
    echo "No default VPC in $TEST_REGION." >&2
    return 1
  fi
  echo "$vpc"
}

# Its subnets, each one after an asterisk, which matches the ID and also the ARN: AWS does
# not say which one the key of the condition brings.
default_subnets() {
  local subnets
  subnets=$(aws ec2 describe-subnets --region "$TEST_REGION" --filters "Name=vpc-id,Values=$1" \
    --query 'Subnets[].SubnetId' --output text)
  if [[ $subnets != subnet-* ]]; then
    echo "No subnet in the default VPC of $TEST_REGION." >&2
    return 1
  fi
  echo "*${subnets//$'\t'/,*}"
}

# A provider created by someone else may not accept the audience the CI sends.
ensure_audience() {
  local provider_arn="$1" audiences
  audiences=$(find_oidc_provider "$provider_arn")
  if [[ $audiences != *"\"$AUDIENCE\""* ]]; then
    echo "Adding audience $AUDIENCE to the existing GitHub OIDC provider."
    aws iam add-client-id-to-open-id-connect-provider \
      --open-id-connect-provider-arn "$provider_arn" --client-id "$AUDIENCE"
  fi
}

stack_output() {
  cfn describe-stacks --stack-name "$STACK" --output text \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue"
}

# API Gateway writes the logs of a REST API with the role that the setting of the region
# names. The stack lives in another region, so the script gives that region the role that the
# stack created. AWS refuses a role that IAM has not yet propagated, and takes one request of
# this kind every 20 seconds.
set_logs_role() {
  local role_arn="$1" errors="$WORKDIR/account.err" attempt
  local try_again="does not have required permissions|could not successfully write to CloudWatch Logs|TooManyRequestsException"

  # The answer is left out: it has the ARN, with the account ID.
  for ((attempt = 1; ; attempt++)); do
    if aws apigateway update-account --region "$TEST_REGION" \
      --patch-operations "op=replace,path=/cloudwatchRoleArn,value=$role_arn" >/dev/null 2>"$errors"; then
      return
    fi
    if ((attempt == 12)) || ! grep -qE "$try_again" "$errors"; then
      cat "$errors" >&2
      echo "The stack is applied, but there is no role for the logs of API Gateway in $TEST_REGION. Run this again." >&2
      return 1
    fi
    sleep 20
  done
}

main() {
  local account provider_arn status create_provider vpc subnets role_arn logs_role_arn file

  # Global, not local: the EXIT trap runs after main has returned.
  WORKDIR=$(mktemp -d)
  trap 'rm -rf "$WORKDIR"' EXIT
  check_revision
  # Run alone, this script has no file beside it: the template, and the program that writes what
  # is sent of it, come from the same commit.
  for file in template.yaml shrink.awk; do
    curl -fsSL "https://raw.githubusercontent.com/$REPO/$REF/infra/test-role/$file" -o "$WORKDIR/$file"
  done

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

  provider_arn="arn:aws:iam::$account:oidc-provider/$OIDC_HOST"
  create_provider=$(should_create_oidc_provider "$status" "$provider_arn")
  if [[ $create_provider == false ]]; then
    ensure_audience "$provider_arn"
  fi

  vpc=$(default_vpc)
  subnets=$(default_subnets "$vpc")
  awk -f "$WORKDIR/shrink.awk" "$WORKDIR/template.yaml" >"$WORKDIR/sent.yaml"
  # shellcheck disable=SC2310 # cfn is a single command: without set -e it still returns its status
  if ! cfn deploy \
    --stack-name "$STACK" \
    --template-file "$WORKDIR/sent.yaml" \
    --parameter-overrides "CreateOidcProvider=$create_provider" "DefaultVpcId=$vpc" "DefaultSubnets=$subnets" \
    --capabilities CAPABILITY_NAMED_IAM \
    --no-fail-on-empty-changeset; then
    echo "Deploy failed. Failed resources:" >&2
    cfn describe-stack-events --stack-name "$STACK" --output table --query \
      "StackEvents[?contains(ResourceStatus, 'FAILED')].[LogicalResourceId, ResourceStatusReason]" >&2 || true
    exit 1
  fi

  logs_role_arn=$(stack_output ApiGatewayLogsRoleArn)
  set_logs_role "$logs_role_arn"

  role_arn=$(stack_output RoleArn)

  cat <<EOF

Test role: $role_arn

Register it as the environment secret, from a terminal outside any agent session:

  gh secret set AWS_TEST_ROLE_ARN --env aws-test --repo $REPO --body '$role_arn'
EOF
}

# Everything runs from here so that a truncated download executes nothing.
main "$@"
