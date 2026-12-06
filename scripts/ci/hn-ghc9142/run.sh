#!/bin/bash

# Usage: scripts/ci/hn-ghc9142/run.sh <output dir> <name> <ghc program> <emulator, or - for none> [ghc options]
# Compiles Maps.hs and prints its mappings of 1 GiB or more, with 0 and 256 MiB of live data, and with +RTS -xr16G.

set -uo pipefail

out=$1
name=$2
ghc=$3
emu=$4
shift 4
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
cp "$here/Maps.hs" "$work/"
if ! (cd "$work" && "$ghc" -O0 -threaded -rtsopts "$@" Maps.hs -o maps) > "$out/compile-$name.txt" 2>&1; then
  cat "$out/compile-$name.txt"
  exit 1
fi
file "$work/maps"

run() {
  if [ "$emu" = - ]; then "$work/maps" "$@"; else "$emu" "$work/maps" "$@"; fi
}

for args in "0" "256" "0 +RTS -xr16G -RTS"; do
  echo "== $name: maps $args"
  # shellcheck disable=SC2086
  run $args 2>&1 | tee -a "$out/run-$name.txt"
done
