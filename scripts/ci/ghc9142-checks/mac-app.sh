#!/bin/bash

set -uo pipefail

dmg=$1
mkdir -p "$2"
out=$(cd "$2" && pwd)

ls -la "$dmg"
hdiutil attach "$dmg" -nobrowse -mountpoint "$RUNNER_TEMP/dmg"
cp -R "$RUNNER_TEMP/dmg/SimpleX.app" "$RUNNER_TEMP/SimpleX.app"
hdiutil detach "$RUNNER_TEMP/dmg"
codesign -dv --verbose=2 "$RUNNER_TEMP/SimpleX.app" > "$out/codesign.txt" 2>&1
cat "$out/codesign.txt"

libs=$(dirname "$(find "$RUNNER_TEMP/SimpleX.app" -name libsimplex.dylib | head -n 1)")
ls -la "$libs" | tee "$out/libs.txt"
for lib in "$libs"/*.dylib; do
  echo "== $(basename "$lib")"
  otool -L "$lib" | tail -n +2
  otool -l "$lib" | grep -A2 LC_RPATH
done > "$out/libs-load-commands.txt"

for lib in "$libs"/*.dylib; do
  id=$(otool -D "$lib" | tail -n +2)
  otool -L "$lib" | tail -n +2 | while read -r ref _; do
    [ "$ref" = "$id" ] && continue
    case "$ref" in
      @rpath/*) [ -e "$libs/${ref#@rpath/}" ] || echo "missing: $(basename "$lib") loads $ref" ;;
      /usr/lib/*|/System/*) ;;
      *) echo "outside the bundle: $(basename "$lib") loads $ref" ;;
    esac
  done
done > "$out/libs-check.txt"
echo "libraries: $(ls "$libs" | wc -l), unresolved references: $(wc -l < "$out/libs-check.txt")"
cat "$out/libs-check.txt"
ls "$libs" | grep -E 'template-haskell|file-io|ghc-boot' || true

export XDG_DATA_HOME="$RUNNER_TEMP/xdg-data" XDG_CONFIG_HOME="$RUNNER_TEMP/xdg-config"
mkdir -p "$XDG_DATA_HOME" "$XDG_CONFIG_HOME"
"$RUNNER_TEMP/SimpleX.app/Contents/MacOS/SimpleX" > "$out/app-stdout.txt" 2> "$out/app-stderr.txt" &
pid=$!
alive=true
for t in 60 120; do
  sleep 60
  screencapture -x "$out/screen-${t}s.png" || echo "screencapture failed"
  if kill -0 "$pid" 2>/dev/null; then echo "alive at $t s"; else echo "exited before $t s"; alive=false; fi
  ls -la "$XDG_DATA_HOME/simplex"
done
kill "$pid" 2>/dev/null
sleep 5
kill -9 "$pid" 2>/dev/null
echo "=== stdout"
head -c 20000 "$out/app-stdout.txt"
echo "=== stderr"
head -c 20000 "$out/app-stderr.txt"

status=0
[ -s "$out/libs-check.txt" ] && status=1
[ "$alive" = true ] || status=1
[ -s "$XDG_DATA_HOME/simplex/simplex_v1_chat.db" ] || { echo "error: no chat database"; status=1; }
[ -s "$XDG_DATA_HOME/simplex/simplex_v1_agent.db" ] || { echo "error: no agent database"; status=1; }
exit "$status"
