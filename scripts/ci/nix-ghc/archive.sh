#!/bin/bash

set -euo pipefail

out=$1
archive="$RUNNER_TEMP/SimpleX.xcarchive"
mkdir -p "$out"

shasum -a 256 ~/Downloads/pkg-ios-aarch64-swift-json.zip | tee "$out/core.sha256"
scripts/ci/ios-sim/prepare-libs.sh
scripts/ios/update-pbxproj.sh

xcodebuild archive -quiet \
  -project apps/ios/SimpleX.xcodeproj \
  -scheme "SimpleX (iOS)" \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$archive" \
  -derivedDataPath "$RUNNER_TEMP/DerivedData" \
  -onlyUsePackageVersionsFromResolvedFile \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  ARCHS=arm64 \
  CODE_SIGNING_ALLOWED=NO

app="$archive/Products/Applications/SimpleX.app"
framework="$app/Frameworks/SimpleXChat.framework/SimpleXChat"
pkg=$(mktemp -d)
mkdir "$pkg/Payload"
cp -R "$app" "$pkg/Payload/"
(cd "$pkg" && zip -qry "$out/SimpleX.ipa" Payload)
{
  echo "| | bytes |"
  echo "|---|---|"
  echo "| SimpleXChat framework | $(stat -f %z "$framework") |"
  size -m "$framework" | awk '$1 == "Section" && ($2 == "__text:" || $2 == "__data:") {sub(":", "", $2); print "| framework " $2 " | " $3 " |"}'
  echo "| app bundle | $(find "$app" -type f -exec stat -f %z {} + | awk '{s += $1} END {print s}') |"
  echo "| zip of the bundle (SimpleX.ipa) | $(stat -f %z "$out/SimpleX.ipa") |"
} | tee "$out/sizes.md"
