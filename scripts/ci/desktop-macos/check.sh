#!/bin/bash

set -uo pipefail

out=$1
arch=$2
here=$(cd "$(dirname "$0")" && pwd)
bin=$out/bin
mkdir -p "$bin" "$out/cli"
failed=0

result() {
  echo "check: $1: $2"
  echo "$1: $2" >> "$out/summary.txt"
  if [ "$2" != ok ]; then failed=1; fi
}

points() {
  python3 -c "import sys; print(round(float(sys.argv[1]) / float(sys.argv[2])))" "$1" "$scale"
}

for tool in rminput rmocr rmcheck; do
  swiftc -O -o "$bin/$tool" "$here/$tool.swift" || { result "compile $tool" failed; exit 1; }
done
sw_vers
"$bin/rminput" access | tee "$out/access.txt"
read -r sw sh scale < <("$bin/rminput" screen)
echo "screen ${sw}x${sh} points, backing scale $scale"

"$bin/rmcheck" "$out/record.log" > "$out/rmcheck.log" 2>&1 &
check_pid=$!
sleep 5
echo "window: $("$bin/rminput" window rmcheck || echo none)"
screencapture -x "$out/1-before.png"
"$bin/rmocr" "$out/1-before.png" "Press here" > "$out/1-before.txt"
cat "$out/1-before.txt"
if grep -q "Screen capture check" "$out/1-before.txt"; then result "screen capture shows the window" ok; else result "screen capture shows the window" failed; fi

found=$(grep -m1 '^FIND' "$out/1-before.txt" || true)
if [ -n "$found" ]; then
  read -r _ px py _ _ <<< "${found%%$'\t'*}"
  x=$(points "$px")
  y=$(points "$py")
  "$bin/rminput" move "$x" "$y"
  sleep 0.5
  "$bin/rminput" click "$x" "$y" 100
  sleep 2
  screencapture -x "$out/2-after-click.png"
  "$bin/rmocr" "$out/2-after-click.png" > "$out/2-after-click.txt"
  if grep -qx pressed "$out/record.log" 2> /dev/null; then result "synthetic click reaches the app" ok; else result "synthetic click reaches the app" failed; fi
  if grep -q "Button pressed" "$out/2-after-click.txt"; then result "screen capture shows the change" ok; else result "screen capture shows the change" failed; fi
  "$bin/rminput" click "$x" $((y - 117)) 80
  sleep 0.5
  "$bin/rminput" type "typed text"
  sleep 1
  if grep -q "typed typed text" "$out/record.log" 2> /dev/null; then result "synthetic typing reaches the app" ok; else result "synthetic typing reaches the app" failed; fi
  printf 'pasted text' | pbcopy
  "$bin/rminput" key a cmd
  "$bin/rminput" key v cmd
  sleep 1
  if grep -q "typed pasted text" "$out/record.log" 2> /dev/null; then result "synthetic paste reaches the app" ok; else result "synthetic paste reaches the app" failed; fi
  screencapture -x "$out/3-after-typing.png"
else
  result "OCR finds the button" failed
fi
cat "$out/record.log" 2> /dev/null
kill "$check_pid" 2> /dev/null

case "$arch" in
  aarch64) asset=simplex-chat-macos-aarch64 ;;
  *) asset=simplex-chat-macos-x86-64 ;;
esac
if curl -fsSL -o "$bin/simplex-chat" "https://github.com/simplex-chat/simplex-chat/releases/download/v7.2.0-beta.0/$asset"; then
  chmod +x "$bin/simplex-chat"
  otool -L "$bin/simplex-chat"
  if "$bin/simplex-chat" -d "$out/cli/check" -e /v -t 3 --user-display-name rmcheck > "$out/cli.log" 2>&1; then result "released CLI runs" ok; else result "released CLI runs" failed; fi
  cat "$out/cli.log"
else
  result "released CLI downloads" failed
fi

python3 --version
cat "$out/summary.txt"
exit "$failed"
