#!/bin/bash
# usage: suite.sh <label> <test binary> [hspec options]... ; the whole suite once, then its failures 5 times
set -u
label=$1 bin=$2
shift 2
mkdir -p out tests/tmp
timeout 90m "$bin" --no-color "$@" > out/full-$label.txt 2>&1
echo "whole suite exit $?"
grep -E '^[0-9]+ examples' out/full-$label.txt || echo "no summary"
grep -o -E 'To rerun use: --match "[^"]*"' out/full-$label.txt | sed -E 's/^To rerun use: --match "(.*)"$/\1/' > out/failed-$label.txt
echo "failed: $(wc -l < out/failed-$label.txt)"
cat out/failed-$label.txt
args=()
while read -r p; do
  if [ -n "$p" ]; then args+=(-m "$p"); fi
done < out/failed-$label.txt
if [ "${#args[@]}" -eq 0 ]; then exit 0; fi
for i in 1 2 3 4 5; do
  timeout 30m "$bin" --no-color "$@" "${args[@]}" > out/rerun-$label-$i.txt 2>&1
  echo "rerun $i exit $?"
  grep -E '^[0-9]+ examples' out/rerun-$label-$i.txt || echo "no summary"
  grep -o -E 'To rerun use: --match "[^"]*"' out/rerun-$label-$i.txt || true
done
exit 0
