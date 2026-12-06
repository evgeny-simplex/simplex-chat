#!/bin/bash

set -euo pipefail

name=$1
run_id=$(gh api "repos/$GITHUB_REPOSITORY/actions/artifacts?name=$name&per_page=100" | jq -r --argjson repository "$GITHUB_REPOSITORY_ID" --arg branch "$GITHUB_REF_NAME" '
  [.artifacts[]
    | select((.expired | not) and .workflow_run.head_repository_id == $repository
        and (.workflow_run.head_branch == $branch or .workflow_run.head_branch == "ep/image-sandbox-all"))]
  | sort_by(.created_at) | last | .workflow_run.id // empty')
if [ -z "$run_id" ] && [ "${2:-}" = optional ]; then
  echo "$name was built by no run of $GITHUB_REF_NAME or ep/image-sandbox-all"
  exit 0
fi
if [ -z "$run_id" ]; then
  echo "::error::$name was built by no run of $GITHUB_REF_NAME or ep/image-sandbox-all"
  exit 1
fi
echo "$name: from run $run_id"
echo "run-id=$run_id" >> "$GITHUB_OUTPUT"
