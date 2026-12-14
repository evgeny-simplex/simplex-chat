#!/bin/bash

# Analyses the heap dumps of the inspect sessions with Eclipse MAT in batch mode: the leak suspects report, and the
# queries of mat-queries.txt ("name<TAB>command"), each as CSV.
# Usage: scripts/ci/desktop-memory/mat.sh <dumps dir> <out dir>

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
dumps=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
mat_version=1.16.1.20250109
mat=$RUNNER_TEMP/mat-tool

curl -fsSL -o "$RUNNER_TEMP/mat.zip" "https://download.eclipse.org/mat/1.16.1/rcp/MemoryAnalyzer-$mat_version-linux.gtk.x86_64.zip"
sha256sum "$RUNNER_TEMP/mat.zip"
mkdir -p "$mat"
unzip -q -o "$RUNNER_TEMP/mat.zip" -d "$mat"
sed -i -e 's/^-Xmx.*/-Xmx12g/' "$mat/mat/MemoryAnalyzer.ini"
grep -- '-Xmx' "$mat/mat/MemoryAnalyzer.ini"

find "$dumps" -name '*.hprof.gz' | sort | while read -r gz; do
  name=$(basename "$(dirname "$gz")")-$(basename "$gz" .hprof.gz)
  dir=$out/$name
  mkdir -p "$dir"
  gunzip -c "$gz" > "$dir/heap.hprof"
  ls -la "$dir/heap.hprof"
  echo "::group::$name: parse and leak suspects"
  "$mat/mat/ParseHeapDump.sh" "$dir/heap.hprof" org.eclipse.mat.api:suspects org.eclipse.mat.api:overview < /dev/null 2>&1 | tail -n 20
  echo "::endgroup::"
  while IFS=$'\t' read -r query command; do
    echo "::group::$name: $query"
    "$mat/mat/ParseHeapDump.sh" "$dir/heap.hprof" "-command=$command" -format=csv -unzip org.eclipse.mat.api:query < /dev/null 2>&1 | tail -n 5 || true
    if [ -d "$dir/heap_Query" ]; then
      mv "$dir/heap_Query" "$dir/query-$query"
    fi
    find "$dir/query-$query" -name '*.csv' -exec head -n 15 {} \; 2> /dev/null || true
    echo "::endgroup::"
  done < "$here/mat-queries.txt"
  rm "$dir/heap.hprof" "$dir"/heap.*.index 2> /dev/null || true
done
find "$out" -maxdepth 2 | sort
