#!/usr/bin/env bash

set -uo pipefail

mkdir -p "$1"
out=$(cd "$1" && pwd)

experiment() {
  local name=$1 status
  (cd apps/multiplatform && ./gradlew --console=plain -Psimplex.assets.dir=../../assets -Pkotlin.compiler.execution.strategy=in-process \
    :common:desktopTest --tests chat.simplex.app.PictureExperimentTest --rerun) < /dev/null > "$out/$name.log" 2>&1
  status=$?
  cp apps/multiplatform/common/build/test-results/desktopTest/TEST-chat.simplex.app.PictureExperimentTest.xml "$out/$name.xml" 2> /dev/null
  echo "$name: Gradle exited with $status, $(grep -c $'^SAMPLE\t' "$out/$name.tsv" 2> /dev/null || echo 0) samples, $(grep $'^END\t' "$out/$name.tsv" 2> /dev/null | tr '\t' ' ' || echo 'no END')"
}

progress() {
  while sleep 60; do
    echo "$((SECONDS - started)) s: $(grep -c $'^GROUP\t' "$out/main.tsv" 2> /dev/null) groups started, $(grep -c $'^SAMPLE\t' "$out/main.tsv" 2> /dev/null) samples"
    if command -v free > /dev/null; then
      free -m | sed -n 2p
    fi
    ps -axo rss=,comm= | sort -rn | head -n 4
  done
}

started=$SECONDS
progress &
watcher=$!
PICTURE_EXPERIMENT_OUT=$out/main.tsv experiment main
kill "$watcher"
echo "main: $((SECONDS - started)) s"
awk -F '\t' '$1 == "SAMPLE" { print $5 "/" $6 "/" $8 }' "$out/main.tsv" | sort -u > "$out/memory.txt"
measured=0
while read -r measurement; do
  measured=$((measured + 1))
  PICTURE_EXPERIMENT_OUT=$out/memory-$measured.tsv PICTURE_EXPERIMENT_MEMORY=$measurement experiment "memory-$measured"
done < "$out/memory.txt"
echo "memory: $measured measurements, $((SECONDS - started)) s since the start"
(cd apps/multiplatform && ./gradlew --stop) > /dev/null

python3 -I scripts/ci/test_picture_experiment.py || exit 1
results=("$out/main.tsv")
for file in "$out"/memory-*.tsv; do
  [ -f "$file" ] && results+=("$file")
done
python3 -I scripts/ci/picture-experiment.py --strict --json "$out/analysis.json" --markdown "$out/analysis.md" "${results[@]}"
status=$?
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$out/analysis.md" >> "$GITHUB_STEP_SUMMARY"
fi
exit "$status"
