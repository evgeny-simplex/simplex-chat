#!/bin/bash

# Builds libsimplex_gen_hs.so, the Haskell generator for Android, with Nix and the zw3rk Hydra's cache, as
# scripts/ci/android/build-core.sh builds the core.
# Usage: spike/ci/gen-hs.sh <aarch64|armv7a> <output dir>
# NIX_CACHE_DIR: a file binary cache to substitute from; NIX_STORE_EXPORT: a file binary cache that receives the
# paths this build compiled, written also when the build fails.

set -euo pipefail

arch=$1
mkdir -p "$2"
out=$(cd "$2" && pwd)
nix_ver=nix-2.22.0
nix_hash=4fed7db867186c01ce2a2077da4a6950ed16232efbf78d0cd19700cff80559f9

tmp=$(mktemp -d)
sudo mkdir -p /nix
sudo chown "$USER" /nix
sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
curl --proto '=https' --tlsv1.2 -sSf -o "$tmp/install" "https://releases.nixos.org/nix/$nix_ver/install"
echo "$nix_hash  $tmp/install" | sha256sum -c
mkdir -p ~/.config/nix
cat > ~/.config/nix/nix.conf << EOF
sandbox = true
max-jobs = auto
cores = 0
experimental-features = nix-command flakes
substituters = https://cache.nixos.org https://cache.zw3rk.com https://cache.iog.io
trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY= loony-tools:pr9m4BkM/5/eSTZlkQyRt57Jz7OMBxNSUiMC4FkcNfk= hydra.iohk.io:f/Ea+s+dFdN+3Y/G+FDgSq+a5NEWhJGzdjvKNGv0/EQ=
EOF
if [ -n "${NIX_CACHE_DIR:-}" ] && [ -d "$NIX_CACHE_DIR" ]; then
  echo "extra-substituters = file://$NIX_CACHE_DIR?trusted=true" >> ~/.config/nix/nix.conf
  du -sh "$NIX_CACHE_DIR"
fi
sh "$tmp/install" --no-daemon
# shellcheck disable=SC1091
. "$HOME/.nix-profile/etc/profile.d/nix.sh"
nix --version

job=".#hydraJobs.x86_64-linux.$arch-android:lib:simplex-gen-hs"
started=$SECONDS
status=0
nix build -L --keep-going --out-link "$tmp/result" "$job" || status=$?
echo "$job: status $status in $(((SECONDS - started) / 60)) min"

if [ "$status" = 0 ]; then
  unzip -o "$tmp"/result/pkg-*.zip -d "$out"
  ls -la "$out"
fi

if [ -n "${NIX_STORE_EXPORT:-}" ]; then
  mkdir -p "$NIX_STORE_EXPORT"
  nix path-info --all --json | jq -r 'if type == "array" then .[] | select(.ultimate == true) | .path else to_entries[] | select(.value.ultimate == true) | .key end' > "$tmp/built.txt"
  echo "paths built here: $(wc -l < "$tmp/built.txt")"
  exported=0
  while read -r path; do
    if nix copy --no-recursive --to "file://$NIX_STORE_EXPORT?compression=zstd" "$path"; then
      exported=$((exported + 1))
    else
      echo "not exported: $path"
    fi
  done < "$tmp/built.txt"
  echo "paths exported: $exported"
  du -sh "$NIX_STORE_EXPORT"
  if [ "$exported" -gt 0 ] && [ -n "${GITHUB_OUTPUT:-}" ]; then echo "exported=yes" >> "$GITHUB_OUTPUT"; fi
fi

exit "$status"
