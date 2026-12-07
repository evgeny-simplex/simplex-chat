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
for picture in "$pictures"/*; do
  cp "$picture" "$products/SimpleX.app/MeasurePictures/"
  cp "$picture" "$products/SimpleX.app/MeasurePictures/fit-$(basename "$picture")"
done
for bundle in SimpleX.app SimpleX.app/PlugIns/SimpleX\ SE.appex ShareMemoryUITests-Runner.app; do
  echo "$bundle:"
  plutil -p "$products/$bundle/Info.plist" | grep -E -A3 '"(CFBundleIdentifier|CFBundleDisplayName|CFBundleExecutable|CFBundleSupportedPlatforms|UIDeviceFamily|UIRequiredDeviceCapabilities|MinimumOSVersion|DTXcode)"'
  codesign -d --entitlements - "$products/$bundle" 2>&1 || true
done

case "$sdk" in
  iphoneos)
    runner=$products/ShareMemoryUITests-Runner.app
    ls -la "$runner/Frameworks"
    missing=0
    for binary in "$runner/ShareMemoryUITests-Runner" "$runner"/Frameworks/*.dylib "$runner"/Frameworks/*.framework/*; do
      if [ -f "$binary" ] && file "$binary" | grep -q Mach-O; then
        echo "$binary: $(vtool -show-build "$binary" | awk '$1 == "minos" {print "minos " $2}' | sort -u | tr '\n' ' ')"
        for library in $(otool -L "$binary" | awk 'NR > 1 && $1 ~ /^@rpath\// {print substr($1, 8)}'); do
          if [ ! -e "$runner/Frameworks/$library" ] && [[ "$library" != libswift* ]]; then
            echo "error: $(basename "$binary") links @rpath/$library, which the runner does not contain"
            missing=1
          fi
        done
      fi
    done
    if [ "$missing" -ne 0 ]; then
      exit 1
    fi
    python3 -I scripts/ci/device-farm/check-arm64.py "$products/SimpleX.app"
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
