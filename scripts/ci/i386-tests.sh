#!/bin/bash

set -euo pipefail

if [ "$#" -lt 2 ]; then
  echo "usage: $0 <log name> <timeout command>" >&2
  exit 1
fi

log=$1
shift
status=0
scripts/ci/run-tests.sh "$@" ./simplex-chat-test ${RTS_OPTIONS:-} 2>&1 | tee "test-logs/$log.log" || status=$?
for core in cores/core.*; do
  if [ -f "$core" ] && [ "${core%.txt}" = "$core" ] && [ ! -f "$core.txt" ]; then
    chmod a+r "$core"
    gdb -batch -ex 'info registers' -ex 'bt 30' -ex 'source scripts/ci/i386-core.py' -ex 'info symbol $pc' -ex 'x/8i $pc' -ex 'thread apply all bt 20' -ex 'info proc mappings' ./simplex-chat-test "$core" 2>&1 | tee "$core.txt" || true
  fi
done
exit "$status"
