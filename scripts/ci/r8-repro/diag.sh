#!/bin/bash
set -uo pipefail

uname -a
sysctl kernel.pid_max
sudo sysctl kernel.pid_max=65535
sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0

work=$(mktemp -d)
base='ubuntu:24.04@sha256:98ff7968124952e719a8a69bb3cccdd217f5fe758108ac4f21ad22e1df44d237'

run() {
  name=$1
  image=$2
  shift 2
  docker run -t -d --name "$name" --device /dev/fuse --cap-add SYS_ADMIN \
    --security-opt apparmor:unconfined --security-opt seccomp:unconfined "$@" "$image"
}

spawn() {
  echo "== $1: pids"
  docker exec -i "$1" sh << 'EOF'
echo "pid_max in the container: $(cat /proc/sys/kernel/pid_max)"
echo "pid of this shell: $$"
i=0
while [ $i -lt 70000 ]; do /bin/true; i=$((i+1)); done
sh -c 'echo "pid after 70000 processes: $$"'
EOF
}

nix_probe() {
  echo "== $1: Nix sandbox"
  docker exec -i "$1" sh << 'EOF'
tmp=$(mktemp -d)
curl -sSf https://releases.nixos.org/nix/nix-2.22.0/install -o "$tmp/nix-install"
printf "%s %s" 4fed7db867186c01ce2a2077da4a6950ed16232efbf78d0cd19700cff80559f9 "$tmp/nix-install" | sha256sum -c
chmod +x "$tmp/nix-install"
"$tmp/nix-install" --no-daemon > "$tmp/install.log" 2>&1 || tail -30 "$tmp/install.log"
. "$HOME/.nix-profile/etc/profile.d/nix.sh"
printf "sandbox = true\nmax-jobs = auto\nexperimental-features = nix-command flakes" > "$tmp/nix.conf"
export NIX_CONF_DIR="$tmp/"
nix --version
nix config show sandbox
nix-build --debug --no-out-link -E 'derivation { name = "pid-probe"; system = "x86_64-linux"; builder = "/bin/sh"; args = [ "-c" "echo pid $$ ppid $PPID > $out" ]; }' > "$tmp/build.log" 2>&1
echo "nix-build exit $?"
grep -i -E "sandbox|namespace" "$tmp/build.log" || echo "no lines with sandbox or namespace"
cat /nix/store/*-pid-probe 2>/dev/null || tail -20 "$tmp/build.log"
EOF
}

docker pull "$base"
run p-script "$base"
spawn p-script
docker exec -u root p-script sh -c 'echo 65535 > /proc/sys/kernel/pid_max'
echo "root writes pid_max in the container: exit $?"
run p-hostpid "$base" --pid=host
spawn p-hostpid

git clone --depth 1 --branch "$TAG" https://github.com/evgeny-simplex/simplex-chat.git "$work/src"
mkdir -p "$work/ctx"
cd "$work/ctx" || exit 1
timeout 1500 env DOCKER_BUILDKIT=1 docker build --progress=plain --no-cache -f "$work/src/Dockerfile.build" -t sx-local-android \
  --build-arg=USER_UID="$(id -u)" --build-arg=USER_GID="$(id -g)" .
echo "docker build exit $?"

run c-script sx-local-android
nix_probe c-script
run c-unmasked sx-local-android --security-opt systempaths=unconfined
nix_probe c-unmasked
