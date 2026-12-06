#!/bin/bash

set -euo pipefail

nix_ver=nix-2.22.0
nix_hash=4fed7db867186c01ce2a2077da4a6950ed16232efbf78d0cd19700cff80559f9
job=".#hydraJobs.aarch64-darwin.aarch64-darwin-ios:lib:simplex-chat"

mkdir -p "$(dirname "$1")"
out="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
tmp=$(mktemp -d)
df -h /
curl --proto '=https' --tlsv1.2 -sSf -o "$tmp/install" "https://releases.nixos.org/nix/$nix_ver/install"
echo "$nix_hash  $tmp/install" | shasum -a 256 -c
cat > "$tmp/nix.conf" << EOF
experimental-features = nix-command flakes
max-jobs = auto
cores = 0
substituters = https://cache.nixos.org https://cache.zw3rk.com https://cache.iog.io
trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY= loony-tools:pr9m4BkM/5/eSTZlkQyRt57Jz7OMBxNSUiMC4FkcNfk= hydra.iohk.io:f/Ea+s+dFdN+3Y/G+FDgSq+a5NEWhJGzdjvKNGv0/EQ=
EOF
sh "$tmp/install" --daemon --yes --no-channel-add --nix-extra-conf-file "$tmp/nix.conf"
# shellcheck disable=SC1091
. /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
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
