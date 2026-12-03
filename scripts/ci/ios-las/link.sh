#!/bin/bash

set -uo pipefail

dd=$1
out=$2
conf=$3
mkdir -p "$out"
syms='_(mblock_address_space|HEAP_ALLOCED_miss|mblock_cache|osReserveHeapMemory)$'

scripts/ci/ios-sim/prepare-libs.sh || exit 1
scripts/ios/update-pbxproj.sh || exit 1
ls -la apps/ios/Libraries/ios
for f in apps/ios/Libraries/ios/libHSsimplex-chat-*-ghc*.a; do
  echo "$f:"
  nm "$f" 2>/dev/null | grep -E " [TtDdSsBbC] $syms" | sort -u
done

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
status=$?
echo "xcodebuild $conf: exit $status"
grep -n -E 'Assertion failed|error:|Linker command failed|\*\* BUILD' "$log" | head -40

bin=$(ls "$dd"/Build/Products/*-iphoneos/SimpleXChat.framework/SimpleXChat)
ls -la "$bin" "$dd"/Build/Products/*-iphoneos/SimpleX.app/SimpleX
otool -l "$bin" | grep -A4 LC_BUILD_VERSION | head -10
echo "RTS symbols in $bin:"
nm "$bin" 2>/dev/null | grep -E " [TtDdSsBbC] $syms" | sort -u
echo "RTS help text of -xr in $bin: $(strings "$bin" | grep -c 'two step allocator')"
exit $status
