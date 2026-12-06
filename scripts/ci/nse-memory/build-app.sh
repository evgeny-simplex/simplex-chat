#!/bin/bash

# Builds the iOS app for the simulator with a core library package, in the configuration of the release,
# and copies it to <out dir>/SimpleX.app, with the records of binary.sh in <out dir>/binary.
# Usage: scripts/ci/nse-memory/build-app.sh <core zip> <derived data> <out dir> [<configuration>]

set -euo pipefail

core=$1
dd=$2
out=$3
conf=${4:-Release}
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p ~/Downloads "$out"
cp "$core" ~/Downloads/pkg-ios-aarch64-swift-json.zip
"$here/../ios-sim/prepare-libs.sh"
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
