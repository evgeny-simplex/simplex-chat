#!/bin/bash

set -euo pipefail

src=$1
ghc_export=$2
out=$3
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
out=$(cd "$out" && pwd)
cd "$src"
git log -1 --format='source: %H %s'
system=$(uname -m | sed 's/^arm64$/aarch64/')-darwin
python3 "$here/flake-tests.py" flake.nix "$system"

job=".#hydraJobs.$system.\"$system:test:simplex-chat-test\""
drv=$(nix path-info --derivation "$job")
ghcdrv=$(nix-store -q --references "$drv" | grep -E -- '-ghc-[0-9.]+\.drv$' | head -1)
echo "job: $drv"
echo "compiler: $ghcdrv"
if [ "$ghcdrv" = "$(cat "$ghc_export/ghc-drv.txt")" ]; then
  nix copy --from "file://$ghc_export/cache" --no-check-sigs $(cat "$ghc_export/paths.txt")
  echo "compiler imported: $(cat "$ghc_export/ghc.txt")"
else
  echo "the exported compiler is $(cat "$ghc_export/ghc-drv.txt"), not used"
fi

started=$SECONDS
if ! result=$(nix build --no-link --print-out-paths "$drv^out"); then
  nix log "$drv" | tail -300 || true
  exit 1
fi
echo "built in $(((SECONDS - started) / 60)) min: $result"
exe=$result/bin/simplex-chat-test
export PATH=/usr/bin:$PATH
disk=$(hdiutil attach -nomount ram://4194304 | tr -d '[:space:]')
diskutil erasevolume APFS tests "$disk" > /dev/null
ln -s /Volumes/tests tests/tmp

status=0
run() {
  local label=$1 minutes=$2 rts=$3 started=$SECONDS code=0
  shift 3
  echo "== $label: +RTS $rts -RTS $*, at most $minutes min"
  : > "$out/$label.log"
  "$exe" +RTS $rts -s"$out/$label-rts.txt" -RTS --failure-report="$out/$label-failures" --print-slow-items=10 "$@" > "$out/$label.log" 2>&1 &
  local pid=$!
  tail -f "$out/$label.log" &
  local tail_pid=$!
  (sleep $((minutes * 60)) && kill "$pid" 2> /dev/null && echo "$label: stopped after $minutes min") &
  local limit_pid=$!
  wait "$pid" || code=$?
  sleep 2
  kill "$limit_pid" "$tail_pid" 2> /dev/null || true
  echo "$label: exit code $code in $(((SECONDS - started) / 60)) min"
  grep -s -E 'Gen  [01]|Total' "$out/$label-rts.txt" || true
  return "$code"
}
rerun() {
  local label=$1 rts=$2
  [ -f "$out/$label-failures" ] || return 0
  cp "$out/$label-failures" "$out/$label-$3-failures"
  run "$label-$3" 20 "$rts" --rerun || true
}

nse="-A256k -H512k -F0.5 -Fd0.3 -c"
nse_tests=(-m "/Mobile API Tests/" -m "/SimpleX chat client/direct tests/")
if ! run keep-cafs 150 "--keep-cafs"; then
  status=1
  rerun keep-cafs "--keep-cafs" again
  rerun keep-cafs "" without
fi
if ! run nse-keep-cafs 45 "$nse --keep-cafs" "${nse_tests[@]}"; then
  status=1
  rerun nse-keep-cafs "$nse --keep-cafs" again
fi
if ! run nse 45 "$nse" "${nse_tests[@]}"; then
  status=1
  rerun nse "$nse" again
fi
exit $status
