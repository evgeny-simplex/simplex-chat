#!/bin/bash

set -euo pipefail

sdk=$1
derived=$2
mkdir -p "$3"
out=$(cd "$3" && pwd)

printf '%s\n' 'SWIFT_ACTIVE_COMPILATION_CONDITIONS = $(inherited) MEASURE_ADDRESS_SPACE' > apps/ios/Local.xcconfig

case "$sdk" in
  iphoneos)
    destination='generic/platform=iOS'
    signing=(CODE_SIGNING_ALLOWED=NO)
    ;;
  iphonesimulator)
    destination='generic/platform=iOS Simulator'
    signing=(ARCHS=arm64 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= CODE_SIGN_ENTITLEMENTS="$PWD/scripts/ci/address-space/empty.entitlements")
    ;;
esac

xcodebuild build-for-testing -quiet \
  -project apps/ios/SimpleX.xcodeproj \
  -scheme "SimpleX Address Space" \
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
for bundle in SimpleX.app "SimpleX.app/PlugIns/SimpleX SE.appex" AddressSpaceUITests-Runner.app; do
  echo "$bundle:"
  plutil -p "$products/$bundle/Info.plist" | grep -E -A3 '"(CFBundleIdentifier|CFBundleExecutable|MinimumOSVersion|DTXcode)"'
  codesign -d --entitlements - "$products/$bundle" 2>&1 || true
done

if [ "$sdk" = iphoneos ]; then
  for app in SimpleX AddressSpaceUITests-Runner; do
    package=$(mktemp -d)
    mkdir "$package/Payload"
    cp -R "$products/$app.app" "$package/Payload/"
    (cd "$package" && zip -qry "$out/${app%-Runner}.ipa" Payload)
    rm -rf "$package"
  done
  ls -la "$out"
fi
