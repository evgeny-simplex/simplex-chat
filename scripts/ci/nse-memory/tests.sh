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
mkdir -p tests/tmp

status=0
run() {
  local label=$1 started=$SECONDS
  shift
  echo "== $label: +RTS $* -RTS"
  if "$exe" +RTS "$@" -s"$out/$label-rts.txt" -RTS --failure-report="$out/$label-failures" > "$out/$label.log" 2>&1; then
    echo "$label: passed in $(((SECONDS - started) / 60)) min"
    return 0
  fi
  echo "$label: failed in $(((SECONDS - started) / 60)) min"
  return 1
}
summary() {
  grep -E '^Finished in|examples?, [0-9]+ failures?' "$out/$1.log" || true
  grep -E '^  [0-9]+\) ' "$out/$1.log" || true
  grep -E 'Gen  [01]|Total' "$out/$1-rts.txt" || true
}
rerun_without() {
  local label=$1
  shift
  cp "$out/$label-failures" "$out/$label-without-failures"
  echo "== $label-without: the failed tests, +RTS $* -RTS"
  "$exe" +RTS "$@" -s"$out/$label-without-rts.txt" -RTS --rerun --failure-report="$out/$label-without-failures" > "$out/$label-without.log" 2>&1 || true
  summary "$label-without"
}

nse="-A256k -H512k -F0.5 -Fd0.3 -c"
for label in nse-keep-cafs keep-cafs; do
  case $label in
    nse-keep-cafs) opts="$nse --keep-cafs"; without=$nse ;;
    keep-cafs) opts="--keep-cafs"; without="" ;;
  esac
  if ! run "$label" $opts; then
    status=1
    rerun_without "$label" $without
  fi
  summary "$label"
done
exit $status
