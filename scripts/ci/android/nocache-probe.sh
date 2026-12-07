#!/bin/bash
set -euo pipefail

arch=$1
mode=$2
out=$3
nix_ver=nix-2.22.0
nix_hash=4fed7db867186c01ce2a2077da4a6950ed16232efbf78d0cd19700cff80559f9
nixos_key=cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=
mkdir -p "$out"
probe=$(cd "$(dirname "$0")" && pwd)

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
trusted-public-keys = $nixos_key loony-tools:pr9m4BkM/5/eSTZlkQyRt57Jz7OMBxNSUiMC4FkcNfk= hydra.iohk.io:f/Ea+s+dFdN+3Y/G+FDgSq+a5NEWhJGzdjvKNGv0/EQ=
EOF
sh "$tmp/install" --no-daemon
. "$HOME/.nix-profile/etc/profile.d/nix.sh"
nix --version

started=$SECONDS
drv=$(nix eval --raw ".#hydraJobs.x86_64-linux.$arch-android:lib:simplex-chat.drvPath")
echo "evaluated in $((SECONDS - started)) s: $drv"
nix derivation show -r "$drv" > "$tmp/drvs.json"
python3 "$probe/nocache-plan.py" "$tmp/drvs.json" "$drv" "$out/plan-$arch.json"

if [ "$mode" = extra ]; then
  mapfile -t extra < <(python3 -c '
import json, sys
p = json.load(open(sys.argv[1]))
for d in sorted(set(p["nixos"]["drvs"]) - set(p["zw3rk"]["drvs"])):
    print(d + "^*")
' "$out/plan-$arch.json")
  echo "building ${#extra[@]} derivations without cache.zw3rk.com"
  [ "${#extra[@]}" -gt 0 ]
  df -h /
  started=$SECONDS
  set +e
  nix build -L --no-link --keep-going \
    --option substituters https://cache.nixos.org \
    --option trusted-public-keys "$nixos_key" \
    "${extra[@]}" 2>&1 | python3 "$probe/nocache-times.py" "$out/build-$arch.log"
  status=${PIPESTATUS[0]}
  set -e
  echo "built in $(((SECONDS - started) / 60)) min, nix exit status $status"
  df -h /
  exit "$status"
fi
