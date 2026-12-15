#!/bin/bash

set -euo pipefail

nix_ver=nix-2.35.6
nix_hash=6f7bf206efb54cd4941fb274930dbc74fdfc16fcb06757ef261c8d7d69cfd60e
tmp=$(mktemp -d)
curl --proto '=https' --tlsv1.2 -sSf -o "$tmp/install" "https://releases.nixos.org/nix/$nix_ver/install"
echo "$nix_hash  $tmp/install" | shasum -a 256 -c
cat > "$tmp/nix.conf" << EOF
experimental-features = nix-command flakes
max-jobs = auto
cores = 0
trusted-users = root $USER
substituters = https://cache.nixos.org https://cache.zw3rk.com https://cache.iog.io
trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY= loony-tools:pr9m4BkM/5/eSTZlkQyRt57Jz7OMBxNSUiMC4FkcNfk= hydra.iohk.io:f/Ea+s+dFdN+3Y/G+FDgSq+a5NEWhJGzdjvKNGv0/EQ=
EOF
sh "$tmp/install" --daemon --yes --no-channel-add --nix-extra-conf-file "$tmp/nix.conf"
echo /nix/var/nix/profiles/default/bin >> "$GITHUB_PATH"
/nix/var/nix/profiles/default/bin/nix --version
