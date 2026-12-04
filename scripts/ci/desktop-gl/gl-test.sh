#!/bin/bash

# Starts desktop apps on a virtual display with Mesa's OpenGL (llvmpipe), in a Debian container, and records
# what the dynamic linker loads and binds for the zstd symbols.
# Usage: scripts/ci/desktop-gl/gl-test.sh <out dir> <name>=<AppImage, deb or desktop-app.tar.gz, path or https URL>[,system-crypto] ...
# system-crypto removes the bundled libcrypto.so.3, so that the app loads the system's.
# Each app starts three times with one home directory: twice as a user starts it, then with LD_DEBUG.
# skiko rejects renderers named llvmpipe; Mesa's force_gl_renderer renames it, so that skiko renders with OpenGL.

set -uo pipefail

out=$1
shift
here=$(cd "$(dirname "$0")" && pwd)
work=${RUNNER_TEMP:-/tmp}/gl-test
mkdir -p "$out" "$work"
summary=$out/summary.txt
: > "$summary"
zstd_names='ZSTD_|ZDICT_|XXH|FSE_|HUF_|HIST_|POOL_|COVER_|ERR_'
export force_gl_renderer="CI llvmpipe"

note() {
  echo "$*" | tee -a "$summary"
}

export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q --no-install-recommends \
  ca-certificates curl xz-utils procps binutils file python3 imagemagick libssl3t64 \
  xvfb xauth mesa-utils libgl1 libglx-mesa0 libgl1-mesa-dri libegl1 libegl-mesa0 libzstd1 \
  libx11-6 libxext6 libxrender1 libxtst6 libxi6 libxrandr2 libxcursor1 libxinerama1 libxkbcommon0 \
  libfreetype6 fontconfig fonts-dejavu-core libasound2t64 libpulse0 libdbus-1-3 libglib2.0-0t64 libgtk-3-0t64 \
  libjpeg62-turbo liblcms2-2 libpng16-16t64 libgif7 libharfbuzz0b \
  > "$out/apt.log" 2>&1 || { tail -n 50 "$out/apt.log"; exit 1; }
dpkg-query -W libc6 libzstd1 libssl3t64 libgl1 libglx-mesa0 libgl1-mesa-dri xvfb 'libllvm*' | tee "$out/versions.txt"

lib=/usr/lib/x86_64-linux-gnu
{
  for f in "$lib"/libzstd.so.1 "$lib"/libcrypto.so.3 "$lib"/libGLX_mesa.so.0 "$lib"/libgallium-*.so "$lib"/libLLVM*.so*; do
    [ -e "$f" ] || continue
    echo "== $f -> $(readlink -f "$f")"
    readelf -d "$f" | grep -E 'NEEDED|SONAME|FLAGS|SYMBOLIC'
    echo "-- dynamic relocations of zstd names"
    readelf -rW "$f" | grep -E " ($zstd_names)" || true
  done
} > "$out/system-libs.txt" 2>&1
grep -E '^==|NEEDED|FLAGS' "$out/system-libs.txt"

Xvfb :99 -screen 0 1280x800x24 -nolisten tcp > "$out/xvfb.log" 2>&1 &
for _ in $(seq 30); do
  [ -S /tmp/.X11-unix/X99 ] && break
  sleep 1
done
export DISPLAY=:99
glxinfo -B > "$out/glxinfo.txt" 2>&1
cat "$out/glxinfo.txt"
note "glx: $(grep -E 'OpenGL renderer string|direct rendering' "$out/glxinfo.txt" | tr '\n' ' ')"

descendants() {
  local p
  for p in $(pgrep -P "$1"); do
    echo "$p"
    descendants "$p"
  done
}

# the JVM's process: the launcher or a descendant of it whose maps have the app's libjvm.so
jvm_pid() {
  local p
  for p in "$2" $(descendants "$2"); do
    if grep -qs "$1/lib/runtime/lib/server/libjvm.so" "/proc/$p/maps"; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

start_app() {
  local name=$1 root=$2 label=$3 secs=$4
  shift 4
  local rd="$out/$name/$label" pid jpid status i alive=no rest launcher
  launcher=$(ls "$root"/bin/*imple* | head -n 1)
  mkdir -p "$rd"
  (
    cd "$rd" || exit 1
    exec env -u XDG_DATA_HOME -u XDG_CONFIG_HOME -u XDG_CACHE_HOME HOME="$work/$name-home" "$@" "$launcher"
  ) > "$rd/stdout.txt" 2> "$rd/stderr.txt" &
  pid=$!
  for i in $(seq "$secs"); do
    sleep 1
    kill -0 "$pid" 2> /dev/null || break
    if [ "$i" = 20 ] && jpid=$(jvm_pid "$root" "$pid"); then
      cp "/proc/$jpid/maps" "$rd/maps.txt"
    fi
  done
  if kill -0 "$pid" 2> /dev/null; then
    alive=yes
    import -window root "$rd/screen.png" 2> /dev/null || true
    if jpid=$(jvm_pid "$root" "$pid"); then
      cp "/proc/$jpid/maps" "$rd/maps.txt"
    fi
    rest=$(descendants "$pid")
    kill "$pid" $rest 2> /dev/null
    sleep 5
    kill -9 "$pid" $rest 2> /dev/null
  fi
  wait "$pid"
  status=$?
  if [ "$alive" = yes ]; then
    note "$name $label: running after ${secs}s, stopped"
  else
    note "$name $label: exited after ${i}s, status $status"
  fi
  if grep -qE 'Cannot create Linux GL context|Fallback to next API|RenderException' "$rd/stdout.txt" "$rd/stderr.txt"; then
    note "$name $label: skiko did not render with OpenGL: $(grep -hE 'Cannot create Linux GL context|Fallback to next API|RenderException' "$rd/stdout.txt" "$rd/stderr.txt" | head -n 3 | tr '\n' ' ')"
  fi
  if grep -qiE 'GraphicsApi|Renderer info' "$rd/stdout.txt" "$rd/stderr.txt"; then
    note "$name $label: skiko: $(grep -hiE -A1 'Renderer info|GraphicsApi' "$rd/stdout.txt" "$rd/stderr.txt" | head -n 6 | tr '\n' ' ')"
  fi
  for f in "$rd/maps.txt" "$rd"/hs_err_pid*.log; do
    [ -e "$f" ] || continue
    note "$name $label: libraries mapped ($(basename "$f")): $(grep -oE '/[^ ]*(libGLX_mesa|libgallium|libzstd|libHSzstd|libcrypto)[^ ]*' "$f" | sort -u | tr '\n' ' ')"
  done
  for f in "$rd"/hs_err_pid*.log; do
    [ -e "$f" ] || continue
    note "$name $label: crash log $(basename "$f")"
    {
      echo "=== $name $label $(basename "$f")"
      grep -E -A3 '^# +(SIGSEGV|SIGBUS|SIGABRT|Problematic frame|JRE version)' "$f"
      sed -n '/^Native frames:/,/^$/p' "$f"
    } | tee -a "$out/crashes.txt"
  done
}

for arg in "$@"; do
  name=${arg%%=*}
  src=${arg#*=}
  option=
  case "$src" in
    *,system-crypto)
      option=system-crypto
      src=${src%,system-crypto}
      ;;
  esac
  dir=$out/$name
  mkdir -p "$dir"
  case "$src" in
    https://*)
      file=$work/downloads/$(basename "$src")
      mkdir -p "$work/downloads"
      [ -e "$file" ] || curl -fsSL --retry 5 -o "$file" "$src" || { note "$name: download failed"; continue; }
      src=$file
      ;;
  esac
  if [ -d "$src" ]; then
    root=$src
  else
    sha256sum "$src" | tee -a "$summary"
    rm -rf "$work/$name"
    mkdir -p "$work/$name"
    case "$src" in
      *.deb)
        dpkg-deb -x "$src" "$work/$name" || { note "$name: extraction failed"; continue; }
        root=$work/$name/opt/simplex
        ;;
      *.tar.gz)
        tar -xzf "$src" -C "$work/$name" || { note "$name: extraction failed"; continue; }
        root=$work/$name/simplex
        ;;
      *)
        chmod +x "$src"
        (cd "$work/$name" && "$src" --appimage-extract > /dev/null) || { note "$name: extraction failed"; continue; }
        root=$work/$name/squashfs-root/usr
        ;;
    esac
  fi
  res=$root/lib/app/resources
  if [ "$option" = system-crypto ]; then
    rm -v "$res/libcrypto.so.3"
  fi
  ls -la "$res" > "$dir/resources.txt"
  note "$name: bundled non-Haskell libraries: $(ls "$res" | grep -v '^libHS' | tr '\n' ' ')"
  if [ -e "$res/libcrypto.so.3" ]; then
    note "$name: bundled libcrypto.so.3 $(strings "$res/libcrypto.so.3" | grep -m 1 -E '^OpenSSL [0-9]'), needs $(readelf -d "$res/libcrypto.so.3" | grep -oE 'NEEDED.*\[[^]]*\]' | grep -oE '\[[^]]*\]' | tr '\n' ' ')"
  fi
  {
    for f in "$res"/*.so*; do
      echo "== $(basename "$f")"
      readelf -d "$f" | grep -E 'NEEDED|SONAME|RUNPATH|RPATH|FLAGS|SYMBOLIC'
    done
  } > "$dir/dynamic.txt" 2>&1
  note "$name: runtime $(tr '\n' ' ' < "$root/lib/runtime/release")"
  note "$name: libjvm $(strings "$root/lib/runtime/lib/server/libjvm.so" | grep -m 3 -E '^17\.0\.[0-9]+\+' | tr '\n' ' ')"
  for f in "$res"/libHSzstd-*.so; do
    note "$name: $(basename "$f"): $(nm -D --defined-only "$f" | grep -cE " [A-Za-z] ($zstd_names)") exported zstd C names"
    readelf --dyn-syms -W "$f" | grep -E ' (ZSTD_freeDCtx|ZSTD_freeDDict|ZSTD_customFree|ZSTD_decompress)$' | tee -a "$summary"
  done

  start_app "$name" "$root" first 45
  start_app "$name" "$root" second 45
  start_app "$name" "$root" lddebug 90 LD_DEBUG=libs,files,scopes,bindings LD_DEBUG_OUTPUT="$dir/lddebug/ld" \
    JAVA_TOOL_OPTIONS=-Dskiko.hardwareInfo.enabled=true
  rd=$dir/lddebug
  if ls "$rd"/ld.* > /dev/null 2>&1; then
    grep -hE "symbol \`($zstd_names)" "$rd"/ld.* | sed -E 's/^ *[0-9]+:\s*//' | sort | uniq -c | sort -rn > "$rd/zstd-bindings.txt"
    grep -hE 'add .* to global scope|dynamically loaded by|needed by|trying file=.*(libzstd|libcrypto)' "$rd"/ld.* > "$rd/load-order.txt"
    grep -h -A4 -E 'object=.*(libzstd|libHSzstd|libcrypto|gallium|GLX_mesa|libapp-lib)' "$rd"/ld.* > "$rd/scopes.txt"
    note "$name lddebug: zstd bindings, from and to:"
    sed -E 's/.*binding file ([^ ]*) \[[0-9]+\] to ([^ ]*) .*/\1 -> \2/' "$rd/zstd-bindings.txt" | sort | uniq -c | tee -a "$summary"
    note "$name lddebug: zstd bindings to libHSzstd: $(grep -c 'to [^ ]*libHSzstd' "$rd/zstd-bindings.txt")"
    grep 'to [^ ]*libHSzstd' "$rd/zstd-bindings.txt" | head -n 20
    note "$name lddebug: loads: $(grep -E 'file=(libzstd\.so\.1|libcrypto\.so\.3|libHSzstd[^ ]*|libapp-lib\.so|libGLX_mesa\.so\.0) .*(needed|loaded) by|trying file=.*(libzstd|libcrypto)' "$rd/load-order.txt" | sed -E 's/^ *[0-9]+:\s*//' | tr '\n' ';')"
    note "$name lddebug: global scope: $(grep -E 'add .*(libzstd|libHS|libapp-lib|libsimplex|libcrypto).* to global scope' "$rd/load-order.txt" | sed -E 's/^ *[0-9]+:\s*//' | tr '\n' ';')"
    xz -T0 -1 "$rd"/ld.*
  fi
  python3 "$here/collide.py" "$res" "$dir"/*/maps.txt > "$dir/collisions.txt" 2>&1
  grep -vE '^(SONAME|SYMBOLS) vlc/' "$dir/collisions.txt" | cut -c1-300
  ls -laR "$work/$name-home/.cache" > "$dir/cache.txt" 2>&1
done

echo "=== summary"
cat "$summary"
