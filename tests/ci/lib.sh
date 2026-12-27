# shellcheck shell=bash disable=SC2034 # the sections read what is set here
# What the sections of test:ci share. Each one, in mise-tasks/test/ci, reads it from
# the root of the repository, and ends with exit "$status".
set -euo pipefail

root=$PWD
# Out of the repository, where an editor would read every copy of a module.
work=$(mktemp -d)
trap 'if [[ $? -eq 0 ]]; then rm -rf "$work"; else echo "the throwaway repositories are in $work" >&2; fi' EXIT

# A hook of Git, or the --exec of a rebase, points these at the real repository,
# and the throwaway ones would be written over it.
git_variables=$(git rev-parse --local-env-vars)
while IFS= read -r variable; do
  unset "$variable"
done <<<"$git_variables"

# Neither the Git configuration nor the hooks of the machine take part.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

status=0

in_repo() {
  git -C "$repo" "$@"
}

# Commits a new line in each of the given files.
commit() {
  local message=$1 file
  shift
  for file in "$@"; do
    mkdir -p "$repo/$(dirname "$file")"
    echo "$message" >>"$repo/$file"
  done
  in_repo add --all
  in_repo commit --quiet --message "$message"
}

# A branch that starts at a main with two modules. The commits on main break
# every rule: only what the branch adds is checked.
repo=$work/start
git init --quiet --initial-branch=main "$repo"
cp cog.toml "$repo"
commit "start" docs/guide.md mise-tasks/check/unit
commit "adds two modules" modules/aws/alpha/main.tf modules/aws/beta/main.tf
in_repo update-ref refs/remotes/origin/main main
in_repo switch --quiet --create feature/work

# Starts a case in its own copy of that repository, left in $repo.
new_case() {
  name=$1
  repo=$work/${name//[ \/]/-}
  cp -R "$work/start" "$repo"
}

# Runs a script on the current case, with the arguments that follow it. It must
# exit as expected, "passes" or "fails", and print the message. Leaves what it
# printed in $output.
expect() {
  local outcome=$1 message=$2 script=$3 actual=passes
  shift 3
  output=$(cd "$repo" && "$root/mise-tasks/$script" "$@" 2>&1) || actual=fails
  if [[ $actual == "$outcome" && $output == *"$message"* ]]; then
    echo "ok   $script: $name"
  else
    echo "FAIL $script: $name: expected that it $outcome with: $message" >&2
    echo "$output" >&2
    status=1
  fi
}

# Checks that the last script did not print a text, which may have a * in the middle.
expect_absent() {
  local text=$1
  if [[ $output == *$text* ]]; then
    echo "FAIL output: $name: it must not print $text: $output" >&2
    status=1
  else
    echo "ok   output: $name: no $text"
  fi
}

# Checks what the scripts left in the account.
expect_account() {
  local expected=$1 actual
  actual=$(<"$FAKE_AWS")
  if [[ $actual == "$expected" ]]; then
    echo "ok   account: $name"
  else
    echo "FAIL account: $name: expected $expected, found $actual" >&2
    status=1
  fi
}

# From where it is called on, the AWS CLI and the like are the fakes in tests/ci/bin.
use_fakes() {
  export PATH=$root/tests/ci/bin:$PATH
  export GITHUB_ACTIONS=true GITHUB_RUN_NUMBER=7 GITHUB_RUN_ATTEMPT=1 FAKE_AWS=$work/account.json
  echo '{}' >"$FAKE_AWS"
  # The fake AWS CLI only accepts the region of the policy of the test role.
  AWS_REGION=$(sed -n 's/^  AWS_REGION: //p' .github/workflows/apply.yml)
  export AWS_REGION
  # What the runner gives to a job that may ask for an OIDC token.
  export ACTIONS_ID_TOKEN_REQUEST_URL="https://token.example.com/?run=1" ACTIONS_ID_TOKEN_REQUEST_TOKEN=token-of-the-job
  export AWS_TEST_ROLE_ARN=arn:aws:iam::123456789012:role/tfbox-ci-test-role
  export FAKE_GITHUB=$work/github
  mkdir "$FAKE_GITHUB"
}

# The jobs of a run, from arguments such as "success 1 check / aws/alpha".
jobs() {
  local run=$1 job conclusion attempt title
  shift
  for job in "$@"; do
    read -r conclusion attempt title <<<"$job"
    printf '{"conclusion": "%s", "name": "%s", "run_attempt": %s}\n' "$conclusion" "$title" "$attempt"
  done >"$FAKE_GITHUB/run-$run"
}

# The files that ci:changes says that test:ci proves.
proved_here=$(sed -n '/^PROVED_BY_TEST_CI/,/^}/s/^    "\(.*\)",$/\1/p' mise-tasks/ci/changes | sort | paste -sd ' ')

# --- the cases of ci:sweep ---

# The first never waits for the time to be up. The second does not insist: it lists,
# deletes and lists again.
sweep=(ci/sweep --interval 0 --timeout 120)
sweep_once=(ci/sweep --interval 0 --timeout 0)
broken="An error occurred (InternalError) when calling the"
busy="An error occurred (ResourceInUseException) when calling the"
