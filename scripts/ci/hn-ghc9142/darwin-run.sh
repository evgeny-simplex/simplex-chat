#!/bin/bash

# Usage: scripts/ci/hn-ghc9142/darwin-run.sh <output dir of compiler.sh>
# Compiles Sleep.hs and lists its VM_ALLOCATE regions of 1 GiB or more with vmmap, without and with +RTS -xr1G,
# then runs it with 700 and 1500 MiB of live data under +RTS -xr1G.

set -uo pipefail

out=$1
ghc=$(cat "$out/ghc.txt")
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
cp "$here/Sleep.hs" "$work/"
(cd "$work" && "$ghc/bin/ghc" -O0 -threaded -rtsopts Sleep.hs -o t) || exit 1
t=$work/t

vm() {
  name=$1
  shift
  "$t" 0 20 "$@" > "$out/run-$name.txt" 2>&1 &
  pid=$!
  sleep 5
  sudo vmmap -w "$pid" > "$out/vmmap-$name.txt" 2>&1
  echo "== $name ($*): VM_ALLOCATE regions of 1 GiB or more"
  grep -E '^VM_ALLOCATE' "$out/vmmap-$name.txt" | grep -E '\[ *[0-9.]+[GT] ' || echo "none"
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
}

vm default
vm xr1G +RTS -xr1G -RTS

for mib in 700 1500; do
  "$t" "$mib" 0 +RTS -xr1G -RTS > "$out/cap-$mib.txt" 2>&1
  echo "== $mib MiB live with -xr1G: exit $?"
  cat "$out/cap-$mib.txt"
done
exit 0
