#!/bin/bash

set -euo pipefail

sdk=$1
pictures=$2
derived=$3
mkdir -p "$4"
out=$(cd "$4" && pwd)

echo 'SWIFT_ACTIVE_COMPILATION_CONDITIONS = $(inherited) MEASURE_SHARE_MEMORY' > apps/ios/Local.xcconfig

case "$sdk" in
  iphoneos)
    destination='generic/platform=iOS'
    signing=(CODE_SIGNING_ALLOWED=NO)
    ;;
  iphonesimulator)
    destination='generic/platform=iOS Simulator'
    signing=(ARCHS=arm64 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= CODE_SIGN_ENTITLEMENTS="$PWD/scripts/ci/device-farm/resigned.entitlements")
    ;;
esac

xcodebuild build-for-testing -quiet \
  -project apps/ios/SimpleX.xcodeproj \
  -scheme "SimpleX Share Memory" \
  -configuration Release \
  -sdk "$sdk" \
  -destination "$destination" \
  -derivedDataPath "$derived" \
  -onlyUsePackageVersionsFromResolvedFile \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  "${signing[@]}"

products="$derived/Build/Products/Release-$sdk"
ls -la "$products" "$products/SimpleX.app/PlugIns"
mkdir -p "$products/SimpleX.app/MeasurePictures"
cp "$pictures"/* "$products/SimpleX.app/MeasurePictures/"
for bundle in SimpleX.app SimpleX.app/PlugIns/SimpleX\ SE.appex ShareMemoryUITests-Runner.app; do
  echo "$bundle:"
  plutil -p "$products/$bundle/Info.plist" | grep -E -A3 '"(CFBundleIdentifier|CFBundleDisplayName|CFBundleExecutable|CFBundleSupportedPlatforms|UIDeviceFamily|UIRequiredDeviceCapabilities|MinimumOSVersion|DTXcode)"'
  codesign -d --entitlements - "$products/$bundle" 2>&1 || true
done

case "$sdk" in
  iphoneos)
    for framework in "$products"/ShareMemoryUITests-Runner.app/Frameworks/*.framework; do
      echo "$(basename "$framework"): $(vtool -show-build "$framework/$(basename "$framework" .framework)" | awk '$1 == "minos" {print "minos " $2}' | sort -u | tr '\n' ' ')"
    done
    vtool -show-build "$products/SimpleX.app/SimpleX" | awk '$1 == "minos" || $1 == "sdk"'
    for app in SimpleX ShareMemoryUITests-Runner; do
      package=$(mktemp -d)
      mkdir "$package/Payload"
      cp -R "$products/$app.app" "$package/Payload/"
      (cd "$package" && zip -qry "$out/${app%-Runner}.ipa" Payload)
      rm -rf "$package"
    done
    ls -la "$out"
    ;;
  iphonesimulator)
    codesign --force --sign - --preserve-metadata=entitlements "$products/SimpleX.app"
    ;;
esac
