#!/bin/bash

# Measures the app's memory and scroll times on a chat of 60 received pictures, master's app against this branch's
# app with several sizes of the cache of decoded pictures, in one iPhone simulator, the variants alternating.
# Usage: scripts/ci/picture-memory/measure.sh <master's checkout> <output dir> <rounds>
# Both apps are built from apps/ios of their checkout, with the core library already in apps/ios/Libraries.

set -euo pipefail

master=$1
out=$2
rounds=$3
branch=$PWD
mkdir -p "$out"

runtime=com.apple.CoreSimulator.SimRuntime.iOS-$(xcrun --sdk iphonesimulator --show-sdk-version | tr . -)
SIM_UDID=$(xcrun simctl create memory-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-17 "$runtime")
echo "simulator $SIM_UDID, runtime $runtime"
xcrun simctl boot "$SIM_UDID"
xcrun simctl bootstatus "$SIM_UDID" -b

for tree in "$branch" "$master"; do
  cat scripts/ci/picture-memory/PictureMemoryTests.swift >> "$tree/apps/ios/SimpleX Snapshots/SnapshotTests.swift"
done

xcode() {
  local tree=$1 derived=$2
  shift 2
  (
    cd "$tree"
    xcodebuild "$@" \
      -project apps/ios/SimpleX.xcodeproj \
      -scheme "SimpleX (iOS)" \
      -configuration Debug \
      -destination "id=$SIM_UDID" \
      -derivedDataPath "$derived" \
      -onlyUsePackageVersionsFromResolvedFile \
      -skipPackagePluginValidation \
      -skipMacroValidation \
      ARCHS=arm64 \
      CODE_SIGN_STYLE=Manual \
      CODE_SIGN_IDENTITY=- \
      DEVELOPMENT_TEAM= \
      PROVISIONING_PROFILE_SPECIFIER=
  )
}

xcode "$branch" "$RUNNER_TEMP/derived-branch" build-for-testing -quiet -only-testing:"SimpleX Snapshots/PictureMemoryTests"
xcode "$master" "$RUNNER_TEMP/derived-master" build-for-testing -quiet -only-testing:"SimpleX Snapshots/PictureMemoryTests"

# name, app, test, PICTURE_CACHE (MiB or weak), PREVIEW_CACHE (MiB, 0 for none, empty for the count limit alone),
# PICTURE_SIDE (the side of the decode box, 4320 when empty)
variants='master master testLoadedPictures - - -
branch-32 branch testLoadedPictures 32 - -
branch-32-s932 branch testLoadedPictures 32 - 932
branch-64-s932 branch testLoadedPictures 64 - 932
branch-128-s932 branch testLoadedPictures 128 - 932
branch-weak-s932 branch testLoadedPictures weak - 932
master master testPreviews - - -
branch-128-p32 branch testPreviews 128 32 -
branch-128-p64 branch testPreviews 128 64 -'

for round in $(seq 1 "$rounds"); do
  while read -r name app test picture preview side; do
    result="$out/$test-$name-$round"
    echo "round $round: $test $name"
    if (
      export TEST_RUNNER_MEMORY_OUT="$result.json" TEST_RUNNER_MEMORY_VARIANT="$name"
      [ "$picture" = - ] || export TEST_RUNNER_PICTURE_CACHE="$picture"
      [ "$preview" = - ] || export TEST_RUNNER_PREVIEW_CACHE="$preview"
      [ "$side" = - ] || export TEST_RUNNER_PICTURE_SIDE="$side"
      xcode "$([ "$app" = master ] && echo "$master" || echo "$branch")" "$RUNNER_TEMP/derived-$app" \
        test-without-building -only-testing:"SimpleX Snapshots/PictureMemoryTests/$test"
    ) < /dev/null > "$result.log" 2>&1; then
      cat "$result.json"
    else
      echo "::warning::$test $name round $round failed"
      tail -n 60 "$result.log"
    fi
  done <<< "$variants"
done

python3 scripts/ci/picture-memory/summary.py "$out" | tee "$out/summary.md"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$out/summary.md" >> "$GITHUB_STEP_SUMMARY"
fi
