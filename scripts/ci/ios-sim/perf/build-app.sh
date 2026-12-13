#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
src=$(cd "$1" && pwd)
derived=$2
mkdir -p "$3"
out=$(cd "$3" && pwd)

(cd "$src" && "$here/../prepare-libs.sh" && scripts/ios/update-pbxproj.sh)
xcodebuild build -quiet \
  -project "$src/apps/ios/SimpleX.xcodeproj" \
  -scheme "SimpleX (iOS)" \
  -configuration Release \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$derived" \
  -onlyUsePackageVersionsFromResolvedFile \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  ARCHS=arm64 \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER=
rm -rf "$out/SimpleX.app" "$out/dSYMs"
cp -R "$derived/Build/Products/Release-iphonesimulator/SimpleX.app" "$out/"
du -sh "$out/SimpleX.app"
mkdir -p "$out/dSYMs"
find "$derived/Build/Products/Release-iphonesimulator" -maxdepth 1 -name '*.dSYM' -exec cp -R {} "$out/dSYMs/" \;
ls -la "$out/dSYMs"
