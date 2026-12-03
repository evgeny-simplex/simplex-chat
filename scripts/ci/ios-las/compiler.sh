#!/bin/bash

set -euo pipefail

out=$1
shift
mkdir -p "$out"

drv=$(nix path-info --derivation "$@" "$JOB")
echo "job: $drv"
nix-store -q --references "$drv" | grep -E -- '-ghc-[0-9.]+\.drv$' | sort -u | tee "$out/ghc-drvs.txt"
ghcdrv=$(grep -E -- '-ghc-9\.14\.1\.drv$' "$out/ghc-drvs.txt" | head -1)
echo "compiler: $ghcdrv"
started=$SECONDS
if ! ghc=$(nix build --no-link --print-out-paths "$ghcdrv^out"); then
  nix log "$ghcdrv" | tail -300 || true
  exit 1
fi
echo "compiler built or fetched in $(((SECONDS - started) / 60)) min: $ghc"
echo "$drv" > "$out/job-drv.txt"
echo "$ghcdrv" > "$out/ghc-drv.txt"
echo "$ghc" > "$out/ghc.txt"
