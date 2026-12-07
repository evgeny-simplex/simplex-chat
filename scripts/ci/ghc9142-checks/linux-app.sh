#!/bin/bash

set -uo pipefail

mkdir -p "$1"
out=$(cd "$1" && pwd)
cli=$2
cli_deb=$3
deb=$4
appimage=${5:-}
status=0

fail() {
  echo "error: $*"
  status=1
}

run_cli() {
  dir="$RUNNER_TEMP/$2"
  mkdir -p "$dir"
  "$1" -d "$dir/simplex_v1" --user-display-name ci -e /v < /dev/null > "$out/$2.txt" 2>&1
  code=$?
  cat "$out/$2.txt"
  ls -la "$dir"
  [ "$code" = 0 ] || fail "$2: exit code $code"
  grep -q '^SimpleX Chat v' "$out/$2.txt" || fail "$2: no version"
  [ -s "$dir/simplex_v1_chat.db" ] || fail "$2: no chat database"
}

run_app() {
  name=$1
  shift
  data="$RUNNER_TEMP/$name-data"
  mkdir -p "$data" "$RUNNER_TEMP/$name-config"
  XDG_DATA_HOME="$data" XDG_CONFIG_HOME="$RUNNER_TEMP/$name-config" "$@" > "$out/$name-stdout.txt" 2> "$out/$name-stderr.txt" &
  pid=$!
  alive=true
  for t in 60 120; do
    sleep 60
    import -window root "$out/$name-${t}s.png"
    if kill -0 "$pid" 2>/dev/null; then echo "$name: alive at $t s"; else echo "$name: exited before $t s"; alive=false; fi
    ls -la "$data/simplex"
  done
  kill "$pid" 2>/dev/null
  sleep 5
  kill -9 "$pid" 2>/dev/null
  echo "=== $name stdout"
  head -c 20000 "$out/$name-stdout.txt"
  echo "=== $name stderr"
  head -c 20000 "$out/$name-stderr.txt"
  echo "=== $name GL lines"
  grep -i -E 'opengl|gl context|egl|glx|render api' "$out/$name-stdout.txt" "$out/$name-stderr.txt"
  [ "$alive" = true ] || fail "$name: exited"
  [ -s "$data/simplex/simplex_v1_chat.db" ] || fail "$name: no chat database"
  [ -s "$data/simplex/simplex_v1_agent.db" ] || fail "$name: no agent database"
}

sudo apt-get update -q
sudo apt-get install -y -q xvfb imagemagick

echo "=== CLI binary"
ls -la "$cli"
"$cli" +RTS --info -RTS | grep -E 'GHC version|Platform|RTS way'
run_cli "$cli" cli

echo "=== CLI deb"
ls -la "$cli_deb"
sudo apt-get install -y -q "$cli_deb" || fail "apt-get install of the CLI deb"
dpkg -s simplex-chat | grep -E '^(Status|Version|Architecture):'
run_cli /usr/bin/simplex-chat cli-deb

echo "=== desktop deb"
ls -la "$deb"
sudo mkdir -p /usr/share/applications /usr/share/desktop-directories
sudo apt-get install -y -q "$deb" || fail "apt-get install of the desktop deb"
dpkg -s simplex | grep -E '^(Status|Version|Architecture):'
launcher=$(dpkg -L simplex | grep -E '/bin/[^/]*imple[^/]*$' | head -n 1)
lib=$(dpkg -L simplex | grep -E '/libsimplex\.so$' | head -n 1)
echo "launcher: $launcher"
echo "library: $lib"
libs=$(dirname "$lib")
ls -la "$libs" | tee "$out/deb-libs.txt"
ls "$libs" | grep -E 'template-haskell|file-io|ghc-boot|rts'
ldd "$libs/libapp-lib.so" > "$out/deb-libapp-ldd.txt"
echo "libraries: $(ls "$libs"/*.so* | wc -l); libapp-lib.so loads $(wc -l < "$out/deb-libapp-ldd.txt"), from the app directory $(grep -c "=> $libs/" "$out/deb-libapp-ldd.txt"), unresolved $(grep -c 'not found' "$out/deb-libapp-ldd.txt")"
grep -v "=> $libs/" "$out/deb-libapp-ldd.txt"
grep 'not found' "$out/deb-libapp-ldd.txt" && fail "unresolved references of libapp-lib.so"
python3 -I "$(dirname "$0")/lib-call.py" "$libs" libsimplex.so || fail "installed libsimplex.so: load and call"

Xvfb :99 -screen 0 1280x800x24 > "$out/xvfb.log" 2>&1 &
sleep 3
export DISPLAY=:99
run_app deb "$launcher"

if [ -n "$appimage" ]; then
  echo "=== AppImage"
  ls -la "$appimage" /dev/fuse
  chmod +x "$appimage"
  run_app appimage "$appimage"
fi

exit "$status"
