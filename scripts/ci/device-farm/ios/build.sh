#!/bin/bash

set -euo pipefail

if [ $# -ne 4 ]; then
  echo "usage: $0 iphoneos|iphonesimulator <WebP sources> <derived data> <output directory>" >&2
  exit 2
fi
sdk=$1
sources=$(cd "$2" && pwd)
derived=$3
mkdir -p "$4"
out=$(cd "$4" && pwd)

case "$sdk" in
  iphoneos)
    destination='generic/platform=iOS'
    signing=(CODE_SIGNING_ALLOWED=NO)
    device_farm_xcode=/Applications/Xcode_26.3.app/Contents/Developer
    if [ -d "$device_farm_xcode" ]; then
      export DEVELOPER_DIR=$device_farm_xcode
    else
      echo "::warning::$device_farm_xcode is absent: the app and its UI test runner are built with the default Xcode"
    fi
    ;;
  iphonesimulator)
    destination='generic/platform=iOS Simulator'
    signing=(ARCHS=arm64 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=)
    ;;
  *)
    echo "usage: $0 iphoneos|iphonesimulator <WebP sources> <derived data> <output directory>" >&2
    exit 2
    ;;
esac

xcodebuild -version | tee "$out/xcode.txt"
xcodebuild build-for-testing -quiet \
  -project apps/ios/SimpleX.xcodeproj \
  -scheme "SimpleX Picture Experiment" \
  -configuration Release \
  -sdk "$sdk" \
  -destination "$destination" \
  -derivedDataPath "$derived" \
  -onlyUsePackageVersionsFromResolvedFile \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) PICTURE_BENCH' \
  "${signing[@]}"

products=$derived/Build/Products/Release-$sdk
mkdir -p "$products/SimpleX.app/PictureExperimentSources"
cp "$sources"/* "$products/SimpleX.app/PictureExperimentSources/"
ls -la "$products" "$products/SimpleX.app/PictureExperimentSources"

case "$sdk" in
  iphoneos)
    for app in "SimpleX:SimpleX" "Tests iOS-Runner:PictureExperimentUITests"; do
      package=$(mktemp -d)
      mkdir "$package/Payload"
      cp -R "$products/${app%%:*}.app" "$package/Payload/"
      (cd "$package" && zip -qry "$out/${app##*:}.ipa" Payload)
      rm -rf "$package"
    done
    vtool -show-build "$products/SimpleX.app/SimpleX" | awk '$1 == "minos" || $1 == "sdk"'
    ls -la "$out"
    ;;
  iphonesimulator)
    codesign --force --sign - --preserve-metadata=entitlements "$products/SimpleX.app"
    ;;
esac
