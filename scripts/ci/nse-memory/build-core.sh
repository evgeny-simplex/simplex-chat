#!/bin/bash

# Builds the iOS core library as the release does, hydraJobs.aarch64-darwin."aarch64-darwin-ios:lib:simplex-chat" of
# flake.nix, from a checkout of simplex-chat, and copies its zip to the output path.
# With an exported compiler (the artifact ios-las-ghc), the compiler is imported when the job requires the same derivation.
# Usage: scripts/ci/nse-memory/build-core.sh <simplex-chat checkout> <output zip> [<exported compiler dir>]

set -euo pipefail

src=$1
out=$2
ghc_export=${3:-}
job='.#hydraJobs.aarch64-darwin."aarch64-darwin-ios:lib:simplex-chat"'
mkdir -p "$(dirname "$out")"
out=$(cd "$(dirname "$out")" && pwd)/$(basename "$out")
cd "$src"
git log -1 --format='source: %H %s'

drv=$(nix path-info --derivation "$job")
echo "job: $drv"
ghcdrv=$(nix-store -q --references "$drv" | grep -E -- '-ghc-[0-9.]+\.drv$' | head -1)
echo "compiler: $ghcdrv"
if [ -n "$ghc_export" ]; then
  if [ "$ghcdrv" = "$(cat "$ghc_export/ghc-drv.txt")" ]; then
    nix copy --from "file://$ghc_export/cache" --no-check-sigs $(cat "$ghc_export/paths.txt")
    echo "compiler imported: $(cat "$ghc_export/ghc.txt")"
  else
    echo "the exported compiler is $(cat "$ghc_export/ghc-drv.txt"), not used"
  fi
fi
ghc=$(nix build --no-link --print-out-paths "$ghcdrv^out")
"$ghc/bin/ghc" --version
grep -n 'LARGE_ADDRESS_SPACE' "$(find "$ghc/lib" -name ghcautoconf.h -path '*/rts-*/include/*' | head -1)" || true

started=$SECONDS
if ! result=$(nix build --no-link --print-out-paths "$drv^out"); then
  nix log "$drv" | tail -300 || true
  exit 1
fi
echo "built in $(((SECONDS - started) / 60)) min: $result"
ls -la "$result"
cp "$result/pkg-ios-aarch64-swift-json.zip" "$out"
shasum -a 256 "$out"
