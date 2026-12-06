#!/bin/bash

set -euo pipefail

job='.#hydraJobs.aarch64-darwin."aarch64-darwin-ios:lib:simplex-chat"'

mkdir -p "$(dirname "$1")"
out="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
df -h /
nix --version

echo "::group::nix build $job"
started=$SECONDS
nix build -L --out-link "$RUNNER_TEMP/result" "$job"
echo "::endgroup::"
echo "$job built in $(((SECONDS - started) / 60)) min"
ls -la "$RUNNER_TEMP/result"/
cp "$RUNNER_TEMP/result/pkg-ios-aarch64-swift-json.zip" "$out"
ls -la "$out"
df -h /
