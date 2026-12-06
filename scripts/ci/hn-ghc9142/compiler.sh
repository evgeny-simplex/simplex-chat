#!/bin/bash

# Usage: scripts/ci/hn-ghc9142/compiler.sh <system> <compilers.nix attribute> <output dir>
# Builds the GHC 9.14.2 compiler of compilers.nix with the haskell.nix revision HN_HEAD and writes its paths to the output dir.

set -uo pipefail

system=$1
target=$2
out=$3
mkdir -p "$out"
here=$(cd "$(dirname "$0")" && pwd)

drv=$(nix eval --impure --raw --expr "(import $here/compilers.nix { haskellNix = builtins.getFlake \"$HN_HEAD\"; compiler = \"ghc9142\"; system = \"$system\"; }).$target.drvPath") || exit 1
echo "compiler: $drv"
echo "$drv" > "$out/ghc-drv.txt"
nix build --dry-run "$drv^out" > "$out/dry-run.txt" 2>&1
grep -E 'will be (built|fetched)' "$out/dry-run.txt"
grep -E '^ +/nix/store/.*\.drv$' "$out/dry-run.txt" | sed 's|^ *||'

started=$SECONDS
if ! ghc=$(nix build --no-link --print-out-paths "$drv^out" 2> >(tee "$out/build-err.txt" >&2)); then
  sleep 1
  for failed in $(grep -o -E "builder for '/nix/store/[^']+\.drv'" "$out/build-err.txt" | grep -o -E '/nix/store/[^'"'"']+\.drv' | sort -u); do
    echo "== nix log $failed"
    nix log "$failed" 2>&1 | tail -400
  done
  exit 1
fi
echo "built or fetched in $(((SECONDS - started) / 60)) min: $ghc"
echo "$ghc" > "$out/ghc.txt"
