#!/bin/bash

# Builds the iOS app for devices without signing, with the core in apps/ios/Libraries/ios, and packs it as an .ipa
# for AWS Device Farm, which re-signs it.
# Usage: scripts/ci/device-farm/build-ipa.sh <derived data> <configuration> <output .ipa>

set -euo pipefail

dd=$1
conf=$2
mkdir -p "$(dirname "$3")"
out="$(cd "$(dirname "$3")" && pwd)/$(basename "$3")"
log="$(dirname "$out")/xcodebuild-$(basename "$out" .ipa).log"

started=$SECONDS
status=0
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
  CODE_SIGNING_ALLOWED=NO > "$log" 2>&1 || status=$?
echo "xcodebuild $conf: exit $status after $(((SECONDS - started) / 60)) min"
grep -n -E 'error:|Linker command failed|\*\* BUILD' "$log" | head -40 || true
[ "$status" -eq 0 ] || exit "$status"

app="$dd/Build/Products/$conf-iphoneos/SimpleX.app"
plist="$app/Info.plist"
for key in CFBundleIdentifier CFBundleExecutable CFBundleShortVersionString CFBundleVersion MinimumOSVersion CFBundleSupportedPlatforms UIDeviceFamily UIRequiredDeviceCapabilities; do
  echo "$key: $(/usr/libexec/PlistBuddy -c "Print :$key" "$plist" 2> /dev/null | tr -s ' \n' ' ' || echo missing)"
done
# Device Farm refuses an app without UIRequiredDeviceCapabilities (IOS_APP_CPU_ARCHITECTURE_VALUE_MISSING)
if ! /usr/libexec/PlistBuddy -c "Print :UIRequiredDeviceCapabilities" "$plist" > /dev/null 2>&1; then
  /usr/libexec/PlistBuddy -c "Add :UIRequiredDeviceCapabilities array" -c "Add :UIRequiredDeviceCapabilities:0 string arm64" "$plist"
  echo "added UIRequiredDeviceCapabilities: arm64"
fi
lipo -info "$app/SimpleX"
ls -la "$app" "$app/Frameworks" "$app/PlugIns" || true

pkg=$(mktemp -d)
mkdir "$pkg/Payload"
cp -R "$app" "$pkg/Payload/"
rm -f "$out"
(cd "$pkg" && zip -qry "$out" Payload)
ls -la "$out"
shasum -a 256 "$out"
