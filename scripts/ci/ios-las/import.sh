#!/bin/bash

set -euo pipefail

src=$1
out=$2
mkdir -p "$out"
nix copy --from "file://$src/cache" --no-check-sigs $(cat "$src/paths.txt")
cp "$src/ghc-drv.txt" "$src/ghc.txt" "$src/job-drv.txt" "$out/"
ghc=$(cat "$out/ghc.txt")
nix-store --verify-path "$ghc"
echo "imported: $ghc"
