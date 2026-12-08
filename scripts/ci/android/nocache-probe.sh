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

export_built() {
  nix key generate-secret --key-name nocache-probe > "$tmp/key"
  mkdir -p "$1"
  nix key convert-secret-to-public < "$tmp/key" > "$1/key.pub"
  nix path-info --all --json | python3 -c '
import json, sys
info = json.load(sys.stdin)
items = info.items() if isinstance(info, dict) else ((i["path"], i) for i in info)
for path, i in items:
    if i and i.get("deriver") and not i.get("signatures") and not path.endswith(".drv"):
        print(path)
' > "$tmp/built"
  echo "exporting $(wc -l < "$tmp/built") paths built here"
  xargs -a "$tmp/built" nix copy --no-recursive --to "file://$1?compression=zstd&secret-key=$tmp/key"
  du -sh "$1"
}

if [ "$mode" = full ]; then
  printf 'sandbox = true\nmax-jobs = auto\nexperimental-features = nix-command flakes' > "$tmp/nix.conf"
  if [ -n "${CACHE_IN:-}" ]; then
    printf '\nextra-substituters = file://%s\nextra-trusted-public-keys = %s' "$CACHE_IN" "$(cat "$CACHE_IN/key.pub")" >> "$tmp/nix.conf"
  fi
  export NIX_CONF_DIR="$tmp/"
  sh "$tmp/install" --no-daemon
  . "$HOME/.nix-profile/etc/profile.d/nix.sh"
  nix --version
  nix show-config | grep -E '^(substituters|trusted-public-keys|extra-substituters) '
  df -h /
  started=$SECONDS
  set +e
  timeout --kill-after=2m "${LIMIT:-0}" nix build -L --keep-going --out-link "$tmp/result" ".#hydraJobs.x86_64-linux.$arch-android:lib:simplex-chat" 2>&1 |
    python3 "$probe/nocache-times.py" "$out/build-$arch.log"
  status=${PIPESTATUS[0]}
  set -e
  echo "built in $(((SECONDS - started) / 60)) min, nix exit status $status"
  df -h /
  if [ "$status" = 124 ] || [ "$status" = 137 ]; then
    export_built "$CACHE_OUT"
    echo "stopped=true" >> "$GITHUB_OUTPUT"
    exit 0
  fi
  [ "$status" = 0 ]
  unzip -p "$tmp"/result/pkg-*.zip libsimplex.so | sha256sum | tee "$out/libsimplex-$arch.sha256"
  echo "with cache.zw3rk.com (android-emu run 47717555590): aarch64 ae7699cc9f8ef14a2ae95a39c128313208d84e3afb49fd941855ca02a03c7d52, armv7a 26c0ac33a508d87e1dd4698c2cd7d0b51eba2d69610be5a0b322f10ade8e6e85"
  exit 0
fi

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
