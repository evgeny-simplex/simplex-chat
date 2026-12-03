#!/bin/bash

set -uo pipefail

system=$1
out=$2
mkdir -p "$out"
nix eval --json ".#hydraJobs.$system" --apply builtins.attrNames | python3 -c 'import json, sys; print("\n".join(json.load(sys.stdin)))' > "$out/attrs-$system.txt"
while read -r attr; do
  a=$(nix path-info --derivation ".#hydraJobs.$system.\"$attr\"" 2>"$out/err-a.txt") || { tail -5 "$out/err-a.txt"; a=error; }
  b=$(nix path-info --derivation --override-input haskellNix "$HN_FIX" ".#hydraJobs.$system.\"$attr\"" 2>"$out/err-b.txt") || { tail -5 "$out/err-b.txt"; b=error; }
  if [ "$a" = "$b" ]; then verdict=same; else verdict=different; fi
  echo "$system.$attr: $verdict" | tee -a "$out/eval-$system.txt"
  echo "  base: $a" | tee -a "$out/eval-$system.txt"
  echo "  fix:  $b" | tee -a "$out/eval-$system.txt"
  for d in "$a" "$b"; do
    [ "$d" = error ] || nix-store -q --references "$d" | grep -E -- '-ghc-[0-9.]+\.drv$' | sort -u | sed 's/^/    ghc: /' | tee -a "$out/eval-$system.txt"
  done
done < "$out/attrs-$system.txt"
