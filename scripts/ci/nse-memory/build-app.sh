#!/bin/bash

set -euo pipefail

core=$1
dd=$2
out=$3
conf=${4:-Release}
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p ~/Downloads "$out"
cp "$core" ~/Downloads/pkg-ios-aarch64-swift-json.zip
"$here/../ios-sim/prepare-libs.sh"
python3 "$here/sim-platform.py" sim apps/ios/Libraries/sim/*.a
scripts/ios/update-pbxproj.sh
ls -la apps/ios/Libraries/sim

started=$SECONDS
xcodebuild build -quiet \
  -project apps/ios/SimpleX.xcodeproj \
  -scheme "SimpleX (iOS)" \
  -configuration "$conf" \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$dd" \
  -onlyUsePackageVersionsFromResolvedFile \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  ARCHS=arm64 \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER=
echo "built in $(((SECONDS - started) / 60)) min"

rm -rf "$out/SimpleX.app"
ditto "$dd/Build/Products/$conf-iphonesimulator/SimpleX.app" "$out/SimpleX.app"
"$here/binary.sh" "$out/SimpleX.app" "$out/binary"
