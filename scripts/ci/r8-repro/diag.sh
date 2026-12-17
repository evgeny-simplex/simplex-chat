#!/bin/bash
set -uo pipefail

uname -a
sysctl kernel.pid_max
sudo sysctl kernel.pid_max=65535
sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0

work=$(mktemp -d)
git clone --depth 1 --branch "$TAG" https://github.com/evgeny-simplex/simplex-chat.git "$work/src"
mkdir -p "$work/ctx"
cd "$work/ctx" || exit 1
if ! DOCKER_BUILDKIT=1 docker build --no-cache -f "$work/src/Dockerfile.build" -t sx-local-android \
  --build-arg=USER_UID="$(id -u)" --build-arg=USER_GID="$(id -g)" . > "$work/docker-build.log" 2>&1; then
  tail -50 "$work/docker-build.log"
  exit 1
fi

run() {
  name=$1
  shift
  docker run -t -d --name "$name" --device /dev/fuse --cap-add SYS_ADMIN \
    --security-opt apparmor:unconfined --security-opt seccomp:unconfined "$@" \
    -v "$work/src:/project" sx-local-android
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

run c-script
spawn c-script
docker exec -u root c-script sh -c 'echo 65535 > /proc/sys/kernel/pid_max'
echo "root writes pid_max in the container: exit $?"
docker exec c-script cat /proc/sys/kernel/pid_max
nix_probe c-script

run c-hostpid --pid=host
spawn c-hostpid

run c-unmasked --security-opt systempaths=unconfined
nix_probe c-unmasked
spawn c-unmasked
