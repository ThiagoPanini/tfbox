#!/usr/bin/env bash
# Runs the gate on what is being pushed: the commits, not the working tree.
# Usage: gate.sh <remote>, with one "<local ref> <local oid> <remote ref>
# <remote oid>" line per pushed ref on stdin, as git gives them to the hook.
set -euo pipefail

remote=${1:?remote name}

# Git points these at the checkout that pushes, and the gate runs in another.
git_variables=$(git rev-parse --local-env-vars)
while IFS= read -r variable; do
  unset "$variable"
done <<<"$git_variables"

# What the remote already has, in the form "^<oid>": mise would hand options such
# as --not to every task of the run.
known=$(git for-each-ref --format='^%(objectname)' "refs/remotes/$remote")
exclusions=()
if [[ -n $known ]]; then
  mapfile -t exclusions <<<"$known"
fi

declare -A tips=()
while read -r _ local_oid _ _; do
  # An all-zero id means that the remote ref is being deleted.
  [[ $local_oid =~ ^0+$ ]] || tips[$local_oid]=1
done

for tip in "${!tips[@]}"; do
  new_commits=("$tip" "${exclusions[@]}")
  count=$(git rev-list --count "${new_commits[@]}")
  if [[ $count -eq 0 ]]; then
    continue
  fi

  # A merge only counts for what was changed while making it: the commits it
  # brings are either listed on their own or already on the remote.
  touched=$(git log --format= --name-only --diff-merges=remerge "${new_commits[@]}" -- modules/aws/)
  touched=$(cut -d/ -f1-3 <<<"$touched" | sort -u)
  modules=()
  while IFS= read -r module; do
    # Skips a module that these commits remove.
    if [[ -n $module ]] && git cat-file -e "$tip:$module/" 2>/dev/null; then
      modules+=("$module")
    fi
  done <<<"$touched"

  echo "pushing $count commit(s) up to ${tip:0:7}; modules touched: ${modules[*]:-none}"
  tasks=(check:lock ::: check:scripts ::: check:test-role ::: check:module-codes ::: check:commits ::: check:secrets "${new_commits[@]}")
  if [[ ${#modules[@]} -gt 0 ]]; then
    tasks+=(::: check "${modules[@]}")
  fi
  mise run --at "$tip" --continue-on-error --output summary "${tasks[@]}" </dev/null
done
