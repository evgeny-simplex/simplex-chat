#!/bin/bash

set -euo pipefail

out=$1
dest=$2
mkdir -p "$dest"
ghcdrv=$(cat "$out/ghc-drv.txt")
nix-store -q --outputs "$ghcdrv" > "$dest/paths.txt"
cat "$dest/paths.txt"
nix copy --to "file://$dest/cache?compression=zstd" $(cat "$dest/paths.txt")
cp "$out/ghc-drv.txt" "$out/ghc.txt" "$out/job-drv.txt" "$dest/"
du -sh "$dest"
