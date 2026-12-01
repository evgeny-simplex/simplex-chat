#!/bin/bash

set -euo pipefail

token=${CLAUDE_CODE_OAUTH_TOKEN:?CLAUDE_CODE_OAUTH_TOKEN must be set}
unset CLAUDE_CODE_OAUTH_TOKEN
here=$(cd "$(dirname "$0")" && pwd)
prompt=$1
shift
minutes=${MINUTES:-45}
if ! [[ "$minutes" =~ ^[0-9]+$ ]] || [ "$minutes" -lt 1 ] || [ "$minutes" -gt 90 ]; then
  echo "error: a session lasts 1 to 90 minutes, not \"$minutes\""
  exit 1
fi
: "${EXPLORE_OUT:?EXPLORE_OUT must be the session directory}"
EXPLORE_APPS="$*"
EXPLORE_DEADLINE=$(($(date +%s) + minutes * 60))
export EXPLORE_APPS EXPLORE_DEADLINE

{
  cat "$here/$prompt"
  echo
  echo "## This session"
  echo
  echo "- It lasts $minutes minutes."
  if [ -d "$EXPLORE_OUT/files" ]; then
    echo "- Files for the desktop app's file dialog:"
    find "$EXPLORE_OUT/files" -type f | sort | sed 's/^/  - /'
  fi
  if [ -n "${FOCUS:-}" ]; then
    echo
    echo "## Focus of this session"
    echo
    echo "Check only what follows, in place of the scenarios and the exploration; the report's table has one row per check."
    echo
    printf '%s\n' "$FOCUS"
  fi
  previous=""
  for app in "$@"; do
    commands=$("$here/ui" "$app" || true)
    if [ "$commands" != "$previous" ]; then
      echo
      echo "## The commands of \`ui $app\`"
      echo
      echo '```'
      echo "$commands"
      echo '```'
      previous=$commands
    fi
  done
} > "$RUNNER_TEMP/prompt.md"

CLAUDE_SCOPE=$here/claude-scope CLAUDE_CODE_OAUTH_TOKEN=$token \
  "$here/../desktop-linux/claude-test.sh" "$EXPLORE_OUT" "$RUNNER_TEMP/claude-transcript.jsonl" "$RUNNER_TEMP/prompt.md"
