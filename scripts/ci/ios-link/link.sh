#!/bin/bash

set -uo pipefail

dd=$1
out=$2
conf=$3
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
log="$out/xcodebuild-$conf.log"

xcodebuild build \
  -project apps/ios/SimpleX.xcodeproj \
  -scheme "SimpleX (iOS)" \
  -configuration "$conf" \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$dd" \
  -onlyUsePackageVersionsFromResolvedFile \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  ARCHS=arm64 \
  CODE_SIGNING_ALLOWED=NO > "$log" 2>&1
echo "xcodebuild $conf: exit $?"
grep -n -E 'Assertion failed|error:|Linker command failed|\*\* BUILD' "$log" | head -40
ls -la "$dd"/Build/Products/*-iphoneos/SimpleXChat.framework/SimpleXChat "$dd"/Build/Products/*-iphoneos/SimpleX.app/SimpleX

if ! python3 "$here/ld-command.py" "$log" SimpleXChat > "$out/ld-$conf.sh"; then
  exit 0
fi
cat "$out/ld-$conf.sh"

variant() {
  name=$1
  shift
  started=$SECONDS
  bash "$out/ld-$conf.sh" "$@" > "$out/ld-$conf-$name.txt" 2>&1
  echo "== $name ($*): exit $?, $((SECONDS - started)) s"
  grep -E 'Assertion|error|PROJECT:|ld_classic|deprecated' "$out/ld-$conf-$name.txt" | head -20
}

variant asis
variant verbose -v -Xlinker -v
variant classic -Xlinker -ld_classic
variant trace -Xlinker -t
tail -5 "$out/ld-$conf-trace.txt"

bash "$out/ld-$conf.sh" -### > "$out/ld-$conf-driver.txt" 2>&1
ldline=$(grep -E '^ *"[^"]*/ld"' "$out/ld-$conf-driver.txt" | tail -1)
if [ -n "$ldline" ]; then
  echo "$ldline" > "$out/ld-$conf-invocation.txt"
  eval "lldb --batch -o run -k 'thread backtrace all' -k 'register read' -k quit -- $ldline" > "$out/ld-$conf-lldb.txt" 2>&1
  echo "== lldb: exit $?"
  grep -E -A40 'stop reason|Assertion' "$out/ld-$conf-lldb.txt" | head -120
fi
exit 0
