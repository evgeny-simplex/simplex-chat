#!/bin/sh
set -eu

out=/verify
attr=".#hydraJobs.x86_64-linux.aarch64-android:lib:simplex-chat"

report() {
  for f in $(ls -tr "$out"); do
    echo "::group::$f, $(wc -l < "$out/$f") lines"
    cat "$out/$f"
    echo "::endgroup::"
  done
}
trap report EXIT

alive() {
  [ -r "/proc/$1/status" ] && ! grep -q '^State:[[:space:]]*Z' "/proc/$1/status"
}

processes() {
  for p in /proc/[0-9]*; do
    exe=$(readlink "$p/exe" 2> /dev/null) || exe=unreadable
    case $exe in /usr/* | /bin/*) continue ;; esac
    cmd=$(tr '\0' ' ' < "$p/cmdline" 2> /dev/null | cut -c1-120)
    [ -n "$cmd" ] || continue
    root=$(readlink "$p/root" 2> /dev/null) || root=unreadable
    if maps=$(cat "$p/maps" 2> /dev/null); then
      case $maps in
        *readdir-sorted.so*) preload="readdir-sorted.so mapped" ;;
        *) preload="readdir-sorted.so absent" ;;
      esac
      libc=$(printf '%s\n' "$maps" | grep -o '/[^ ]*/libc\.so\.6' | head -n 1)
    else
      preload="maps unreadable"
      libc=unknown
    fi
    if environ=$(tr '\0' '\n' < "$p/environ" 2> /dev/null); then
      env=$(printf '%s\n' "$environ" | grep '^LD_PRELOAD=') || env="LD_PRELOAD unset"
    else
      env="environ unreadable"
    fi
    echo "${p#/proc/} [$cmd] exe=$exe root=$root, $preload, libc=${libc:-none}, $env"
  done
}

step() {
  echo "$(date -u +%T) $1" >> "$out/timeline.txt"
}

cd /project
{
  echo "user: $(id)"
  echo "LD_PRELOAD=${LD_PRELOAD:-}"
  echo "Ubuntu glibc: $(ldd --version | head -n 1)"
  if [ -e /usr/local/lib/readdir-sorted.so ]; then
    objdump -T /usr/local/lib/readdir-sorted.so > "$out/preload-symbols.txt"
    echo "symbol versions that readdir-sorted.so requires: $(grep -o 'GLIBC_[0-9.]*' "$out/preload-symbols.txt" | sort -u -V | tr '\n' ' ')"
  else
    echo "/usr/local/lib/readdir-sorted.so: absent"
  fi
} > "$out/image.txt"

head -n 43 scripts/android/build-android.sh > "$out/build-android-1-43.sh"
. "$out/build-android-1-43.sh"

step nix_install
nix_install > "$out/install.out" 2> "$out/install.err"
step nix_setup
nix_setup
export NIX_CONFIG='extra-substituters = https://cache.zw3rk.com https://cache.iog.io
extra-trusted-public-keys = loony-tools:pr9m4BkM/5/eSTZlkQyRt57Jz7OMBxNSUiMC4FkcNfk= hydra.iohk.io:f/Ea+s+dFdN+3Y/G+FDgSq+a5NEWhJGzdjvKNGv0/EQ='
{
  echo "NIX_CONF_DIR=$NIX_CONF_DIR"
  cat "$NIX_CONF_DIR/nix.conf"
  echo
  echo "NIX_CONFIG=$NIX_CONFIG"
  echo "nix: $(command -v nix)"
  file -L "$(command -v nix)"
} > "$out/nix-setup.txt"

step "nix --version"
nix --version > "$out/version.out" 2> "$out/version.err"
LD_DEBUG=libs nix --version > /dev/null 2> "$out/ld-debug-libs.txt"
nix config show > "$out/config.out" 2> "$out/config.err"

step "nix flake metadata"
nix flake metadata . > "$out/metadata.out" 2> "$out/metadata.err"

step "nix eval"
: > "$out/processes-sampled.txt"
nix eval --raw "$attr.drvPath" > "$out/eval.out" 2> "$out/eval.err" &
pid=$!
sleep 2
grep -E 'readdir-sorted|/libc\.so|/ld-linux' "/proc/$pid/maps" > "$out/eval-maps.txt" 2>&1 || true
while alive "$pid"; do
  processes >> "$out/processes-sampled.txt"
  sleep 1
done
wait "$pid"
sort -u "$out/processes-sampled.txt" | sort -n -s -k1,1 > "$out/processes.txt"
rm "$out/processes-sampled.txt"

step "nix build --dry-run"
nix build --dry-run "$attr" > "$out/dry-run.out" 2> "$out/dry-run.err"
step done
