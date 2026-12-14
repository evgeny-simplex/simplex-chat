#!/bin/bash

set -euo pipefail

out=$1
core=~/Downloads/pkg-ios-aarch64-swift-json.zip
derived="$out/DerivedData"
archive="$out/SimpleX.xcarchive"
mkdir -p "$out"

shasum -a 256 "$core" | tee "$out/core.sha256"
scripts/ci/ios-sim/prepare-libs.sh
scripts/ios/update-pbxproj.sh

lib=$(ls apps/ios/Libraries/ios/libHSsimplex-chat-*-ghc*.a)
python3 -I scripts/ci/core-size-ios/macho-objects.py "$lib" > "$out/objects.tsv"
tail -n 1 "$out/objects.tsv"
head -n 12 "$out/objects.tsv"

status=0
xcodebuild archive \
  -project apps/ios/SimpleX.xcodeproj \
  -scheme "SimpleX (iOS)" \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$archive" \
  -derivedDataPath "$derived" \
  -onlyUsePackageVersionsFromResolvedFile \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  ARCHS=arm64 \
  CODE_SIGNING_ALLOWED=NO \
  LD_GENERATE_MAP_FILE=YES > "$out/archive.log" 2>&1 || status=$?
grep -n -E 'error:|\*\* ARCHIVE' "$out/archive.log" | head -40 || true
[ "$status" -eq 0 ]

app="$archive/Products/Applications/SimpleX.app"
fw="$app/Frameworks/SimpleXChat.framework/SimpleXChat"
{
  echo "== files over 100 KB"
  find "$app" -type f -size +100k -exec stat -f '%z %N' {} + | sort -rn
  echo "== bundle total bytes"
  find "$app" -type f -exec stat -f '%z' {} + | awk '{s += $1} END {print s}'
  for bin in "$app/SimpleX" "$fw" "$app/PlugIns/SimpleX NSE.appex/SimpleX NSE" "$app/PlugIns/SimpleX SE.appex/SimpleX SE"; do
    echo "== $bin"
    stat -f '%z bytes' "$bin"
    size -m "$bin"
  done
} | tee "$out/sizes.txt"

map=$(find "$derived" -name 'SimpleXChat-LinkMap-*.txt' | head -n 1)
gzip -c "$map" > "$out/SimpleXChat-LinkMap.txt.gz"
ls -la "$out/SimpleXChat-LinkMap.txt.gz"

instructions="$out/instructions.txt"
if xcrun objdump -d --no-show-raw-insn --mattr=+v8.5a "$fw" | awk '$1 ~ /^[0-9a-f]+:$/ {print $1, $2}' > "$instructions"; then
  awk '{print $2}' "$instructions" | sort | uniq -c | sort -rn > "$out/mnemonics.txt"
  grep -E ' (ld(add|clr|eor|set|smax|smin|umax|umin)[a-z]*|st(add|clr|eor|set|smax|smin|umax|umin)[a-z]*|swp[a-z]*|cas[a-z]*|ldapr[a-z]*|ldapur[a-z]*|stlur[a-z]*|crc32[a-z]*)$' "$instructions" > "$out/v81-instructions.txt" || true
  echo "instructions: $(wc -l < "$instructions"), of ARMv8.1 and later atomics, RCpc and CRC32: $(wc -l < "$out/v81-instructions.txt")" | tee -a "$out/sizes.txt"
  awk '{print $2}' "$out/v81-instructions.txt" | sort | uniq -c | sort -rn | tee -a "$out/sizes.txt"
else
  echo "disassembly failed" | tee -a "$out/sizes.txt"
fi
rm -f "$instructions"

pkg=$(mktemp -d)
mkdir "$pkg/Payload"
cp -R "$app" "$pkg/Payload/"
(cd "$pkg" && zip -qry "$out/SimpleX-archive.ipa" Payload)
ls -la "$out/SimpleX-archive.ipa" | tee -a "$out/sizes.txt"
rm -rf "$derived" "$archive" "$pkg"
