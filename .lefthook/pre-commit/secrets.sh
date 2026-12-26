#!/usr/bin/env bash
# Looks for secrets in what is about to be committed. The push looks again, in every
# commit and in the messages, but by then the fix has to rewrite the commit.
set -euo pipefail

# See mise-tasks/check/secrets.
unset BETTERLEAKS_VALIDATE BETTERLEAKS_ANALYZE

# The configuration has an account ID that it accepts in its own file, and here the
# scan does not know the path.
files=$(git -c core.quotePath=false diff --cached --name-only --diff-filter=d -- . ":(exclude).betterleaks.toml")
status=0
while IFS= read -r file; do
  [[ -n $file ]] || continue
  changes=$(git diff --cached --no-ext-diff --no-color --unified=0 -- ":(literal)$file")
  added=$(sed -n '/^+++ /d; s/^+//p' <<<"$changes")
  if ! report=$(betterleaks stdin --config .betterleaks.toml --redact --no-banner --no-allow-signatures <<<"$added" 2>&1); then
    printf '%s\nsecret in %s\n' "$report" "$file" >&2
    status=1
  fi
done <<<"$files"

if [[ $status -ne 0 ]]; then
  echo "in an example ARN, use the account 123456789012" >&2
fi
exit "$status"
