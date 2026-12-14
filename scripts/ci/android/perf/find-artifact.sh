#!/bin/bash

# Finds the newest run of this repository, on any of its branches, that uploaded an unexpired artifact with this
# name, and writes its id as run-id to GITHUB_OUTPUT. Needs GH_TOKEN with actions: read.
# Usage: scripts/ci/android/perf/find-artifact.sh <artifact name>
# Unlike desktop-linux/earlier-run.sh it takes other branches' builds: this workflow runs only on the agents' fork,
# whose branches only the agents push, and the core libraries of the measured commits come from their branches.

set -euo pipefail

name=$1
run_id=$(gh api "repos/$GITHUB_REPOSITORY/actions/artifacts?name=$name&per_page=100" | jq -r --argjson repo "$GITHUB_REPOSITORY_ID" '
  [.artifacts[] | select((.expired | not) and .workflow_run.head_repository_id == $repo)]
  | sort_by(.created_at) | last | .workflow_run.id // empty')
if [ -n "$run_id" ]; then
  echo "$name: from run $run_id"
  echo "run-id=$run_id" >> "$GITHUB_OUTPUT"
else
  echo "$name: not built yet"
fi
