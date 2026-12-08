#!/bin/bash

# Analyzes every pass under an output directory of run.sh (analyze.py) and writes <out dir>/report.md (report.py),
# also to the job summary. The perfetto Python package, which reads Perfetto traces, goes into a virtual environment.
# Usage: scripts/ci/android/perf/analyze-all.sh <out dir> <title> <build>...

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
out=$1
title=$2
shift 2
venv=${RUNNER_TEMP:-/tmp}/perf-venv
if [ ! -x "$venv/bin/python" ]; then
  python3 -m venv "$venv"
  "$venv/bin/pip" install --quiet perfetto
fi
"$venv/bin/pip" show perfetto | grep -E '^(Name|Version)'

for dir in "$out"/*/*/; do
  [ -f "$dir/steps.txt" ] || continue
  echo "::group::analyze $dir"
  "$venv/bin/python" "$here/analyze.py" "$dir" || echo "::error::analysis of $dir failed"
  echo "::endgroup::"
done
"$venv/bin/python" "$here/report.py" "$out" "$title" "$@" > "$out/report.md"
"$venv/bin/python" "$here/rt-slices.py" "$out" "$@" >> "$out/report.md" || echo "::error::rt-slices.py failed"
"$venv/bin/python" "$here/images.py" "$out" "$@" >> "$out/report.md" || echo "::error::images.py failed"
cat "$out/report.md"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$out/report.md" >> "$GITHUB_STEP_SUMMARY"
fi
