#!/bin/bash
set -euo pipefail

flake=$1
arch=$2
seed_store=$3
seed_tmp=$4
out=$5
override=${6:-}

nix_ver=nix-2.22.0
nix_hash=4fed7db867186c01ce2a2077da4a6950ed16232efbf78d0cd19700cff80559f9
job=".#hydraJobs.x86_64-linux.$arch-android:lib:simplex-chat"
overrides=()
if [ -n "$override" ]; then
  overrides=(--override-input haskellNix "$override")
fi
mkdir -p "$out"

make_fs() {
  local image=$1 size=$2 seed=$3 dir=$4
  sudo truncate -s "$size" "$image"
  sudo mkfs.ext4 -q -F -E hash_seed="$seed" "$image"
  sudo mkdir -p "$dir"
  sudo mount -o loop "$image" "$dir"
  sudo chown "$USER" "$dir"
  sudo tune2fs -l "$(findmnt -n -o SOURCE "$dir")" | grep -i "hash seed"
}

readdir_order() {
  local dir=$1/readdir-order
  mkdir -p "$dir"
  for i in $(seq 1 300); do
    : > "$dir/unit-$i.conf"
  done
  ls -f "$dir" | grep '\.conf$'
}

install_nix() {
  local tmp
  tmp=$(mktemp -d)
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
  sh "$tmp/install" --no-daemon
  # shellcheck disable=SC1091
  . "$HOME/.nix-profile/etc/profile.d/nix.sh"
  nix --version
}

so_hash() {
  unzip -p "$1"/pkg-*.zip libsimplex.so | sha256sum | cut -d' ' -f1
}

make_fs /repro-store.img 120G "$seed_store" /nix
make_fs /repro-tmp.img 40G "$seed_tmp" /repro-tmp
readdir_order /nix > "$out/readdir-store.txt"
readdir_order /repro-tmp > "$out/readdir-tmp.txt"
if cmp -s "$out/readdir-store.txt" "$out/readdir-tmp.txt"; then
  echo "readdir order: equal on both file systems"
else
  echo "readdir order: differs between the file systems"
fi
head -5 "$out/readdir-store.txt" "$out/readdir-tmp.txt"

install_nix
cd "$flake"
git log -1 --format='%H %s'
if [ -n "$override" ]; then
  nix flake lock "${overrides[@]}" --output-lock-file "$out/flake.lock"
else
  cp flake.lock "$out/flake.lock"
fi
mkdir -p /nix/build-tmp /repro-tmp/build-tmp

echo "::group::build 1, build directories on the store file system"
started=$SECONDS
TMPDIR=/nix/build-tmp nix build -L "${overrides[@]}" --out-link "$RUNNER_TEMP/result" "$job"
echo "::endgroup::"
echo "build 1: $(((SECONDS - started) / 60)) min"
result=$(readlink -f "$RUNNER_TEMP/result")
mkdir -p "$out/build1"
unzip -o "$result"/pkg-*.zip -d "$out/build1"
echo "build 1 libsimplex.so: $(so_hash "$result")" | tee -a "$out/hashes.txt"

echo "::group::build 2, the last derivation rebuilt with its build directory on the other file system"
started=$SECONDS
set +e
TMPDIR=/repro-tmp/build-tmp nix build -L "${overrides[@]}" --rebuild --keep-failed --no-link "$job"
rebuild=$?
set -e
echo "::endgroup::"
echo "build 2: $(((SECONDS - started) / 60)) min, nix exit status $rebuild"
if [ -e "$result.check" ]; then
  mkdir -p "$out/build2"
  unzip -o "$result.check"/pkg-*.zip -d "$out/build2"
  echo "build 2 libsimplex.so: $(so_hash "$result.check")" | tee -a "$out/hashes.txt"
else
  echo "build 2 libsimplex.so: $(so_hash "$result")" | tee -a "$out/hashes.txt"
fi

drv=$(nix path-info "${overrides[@]}" --derivation "$job")
echo "$drv" > "$out/drv.txt"
echo "$result" > "$out/out.txt"
nix derivation show -r "$drv" | gzip > "$out/drvs.json.gz"
nix path-info --all --json | gzip > "$out/paths.json.gz"
df -h / /nix /repro-tmp
