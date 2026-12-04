#!/bin/bash

# Starts desktop AppImages on a virtual display with Mesa's OpenGL (llvmpipe), in a Debian container, and records
# what the dynamic linker loads and binds for the zstd symbols.
# Usage: scripts/ci/desktop-gl/gl-test.sh <out dir> <name>=<AppImage path or https URL> ...
# Each app starts three times with one home directory: twice as a user starts it, then with LD_DEBUG.

set -uo pipefail

out=$1
shift
here=$(cd "$(dirname "$0")" && pwd)
work=${RUNNER_TEMP:-/tmp}/gl-test
mkdir -p "$out" "$work"
summary=$out/summary.txt
: > "$summary"
zstd_names='ZSTD_|ZDICT_|XXH|FSE_|HUF_|HIST_|POOL_|COVER_|ERR_'

note() {
  echo "$*" | tee -a "$summary"
}

export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q --no-install-recommends \
  ca-certificates curl xz-utils procps binutils file python3 imagemagick \
  xvfb xauth mesa-utils libgl1 libglx-mesa0 libgl1-mesa-dri libegl1 libegl-mesa0 libzstd1 \
  libx11-6 libxext6 libxrender1 libxtst6 libxi6 libxrandr2 libxcursor1 libxinerama1 libxkbcommon0 \
  libfreetype6 fontconfig fonts-dejavu-core libasound2t64 libpulse0 libdbus-1-3 libglib2.0-0t64 libgtk-3-0t64 \
  > "$out/apt.log" 2>&1 || { tail -n 50 "$out/apt.log"; exit 1; }
dpkg-query -W libc6 libzstd1 libgl1 libglx-mesa0 libgl1-mesa-dri xvfb 'libllvm*' | tee "$out/versions.txt"

lib=/usr/lib/x86_64-linux-gnu
{
  for f in "$lib"/libzstd.so.1 "$lib"/libGLX_mesa.so.0 "$lib"/libgallium-*.so "$lib"/libLLVM*.so* "$lib"/dri/swrast_dri.so; do
    [ -e "$f" ] || continue
    echo "== $f -> $(readlink -f "$f")"
    readelf -d "$f" | grep -E 'NEEDED|SONAME|FLAGS|SYMBOLIC'
    echo "-- dynamic relocations of zstd names"
    readelf -rW "$f" | grep -E " ($zstd_names)" || true
  done
} > "$out/system-libs.txt" 2>&1
cat "$out/system-libs.txt"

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
    if grep -qs "$1/usr/lib/runtime/lib/server/libjvm.so" "/proc/$p/maps"; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

start_app() {
  local name=$1 app=$2 label=$3 secs=$4
  shift 4
  local rd="$out/$name/$label" pid jpid status i alive=no rest
  mkdir -p "$rd"
  (
    cd "$rd" || exit 1
    exec env -u XDG_DATA_HOME -u XDG_CONFIG_HOME -u XDG_CACHE_HOME HOME="$work/$name-home" "$@" "$app/AppRun"
  ) > "$rd/stdout.txt" 2> "$rd/stderr.txt" &
  pid=$!
  for i in $(seq "$secs"); do
    sleep 1
    kill -0 "$pid" 2> /dev/null || break
    if [ "$i" = 20 ] && jpid=$(jvm_pid "$app" "$pid"); then
      cp "/proc/$jpid/maps" "$rd/maps.txt"
    fi
  done
  if kill -0 "$pid" 2> /dev/null; then
    alive=yes
    import -window root "$rd/screen.png" 2> /dev/null || true
    if jpid=$(jvm_pid "$app" "$pid"); then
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
  if grep -qiE 'skiko|opengl|graphicsapi' "$rd/stdout.txt" "$rd/stderr.txt"; then
    note "$name $label: skiko lines: $(grep -hiE 'skiko|opengl|graphicsapi' "$rd/stdout.txt" "$rd/stderr.txt" | head -n 8 | tr '\n' ' ')"
  fi
  for f in "$rd/maps.txt" "$rd"/hs_err_pid*.log; do
    [ -e "$f" ] || continue
    note "$name $label: GL and zstd libraries mapped ($(basename "$f")): $(grep -oE '/[^ ]*(libGLX_mesa|libgallium|swrast_dri|libLLVM|libzstd|libHSzstd)[^ ]*' "$f" | sort -u | tr '\n' ' ')"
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
  dir=$out/$name
  mkdir -p "$dir"
  case "$src" in
    https://*)
      curl -fsSL --retry 5 -o "$work/$name.AppImage" "$src" || { note "$name: download failed"; continue; }
      src=$work/$name.AppImage
      ;;
  esac
  chmod +x "$src"
  sha256sum "$src" | tee -a "$summary"
  rm -rf "$work/$name"
  mkdir -p "$work/$name"
  (cd "$work/$name" && "$src" --appimage-extract > /dev/null) || { note "$name: extraction failed"; continue; }
  app=$work/$name/squashfs-root
  res=$app/usr/lib/app/resources
  ls -la "$res" > "$dir/resources.txt"
  {
    for f in "$res"/*.so*; do
      echo "== $(basename "$f")"
      readelf -d "$f" | grep -E 'NEEDED|SONAME|RUNPATH|RPATH|FLAGS|SYMBOLIC'
    done
  } > "$dir/dynamic.txt" 2>&1
  grep -E 'JAVA_VERSION|IMPLEMENTOR' "$app/usr/lib/runtime/release" | tee -a "$summary"
  for f in "$res"/libHSzstd-*.so; do
    note "$name: $(basename "$f"): $(nm -D --defined-only "$f" | grep -cE " [A-Za-z] ($zstd_names)") exported zstd C names"
    readelf --dyn-syms -W "$f" | grep -E ' (ZSTD_freeDCtx|ZSTD_freeDDict|ZSTD_customFree|ZSTD_decompress|ZSTD_compress)$' | tee -a "$summary"
  done

  start_app "$name" "$app" first 45
  start_app "$name" "$app" second 45
  start_app "$name" "$app" lddebug 90 LD_DEBUG=files,scopes,bindings LD_DEBUG_OUTPUT="$dir/lddebug/ld" \
    JAVA_TOOL_OPTIONS=-Dskiko.hardwareInfo.enabled=true
  rd=$dir/lddebug
  if ls "$rd"/ld.* > /dev/null 2>&1; then
    grep -hE "symbol \`($zstd_names)" "$rd"/ld.* | sed -E 's/^ *[0-9]+:\s*//' | sort | uniq -c | sort -rn > "$rd/zstd-bindings.txt"
    grep -hE 'add .* to global scope|dynamically loaded by|file=.*(zstd|GLX|gallium|LLVM|libGL\.so|skiko|app-lib|simplex|HSrts|jvm|vlc)' "$rd"/ld.* > "$rd/load-order.txt"
    grep -h -A4 -E 'object=.*(libzstd|libHSzstd|gallium|GLX_mesa|libGL\.so|swrast)' "$rd"/ld.* > "$rd/scopes.txt"
    note "$name lddebug: zstd bindings, from and to:"
    sed -E 's/.*binding file ([^ ]*) \[[0-9]+\] to ([^ ]*) .*/\1 -> \2/' "$rd/zstd-bindings.txt" | sort | uniq -c | tee -a "$summary"
    head -n 40 "$rd/zstd-bindings.txt"
    grep -E 'to global scope' "$rd/load-order.txt" | tee -a "$summary"
    xz -T0 -1 "$rd"/ld.*
  fi
  python3 "$here/collide.py" "$res" "$dir"/*/maps.txt > "$dir/collisions.txt" 2>&1
  head -n 80 "$dir/collisions.txt"
  ls -laR "$work/$name-home/.cache" > "$dir/cache.txt" 2>&1
done

echo "=== summary"
cat "$summary"
