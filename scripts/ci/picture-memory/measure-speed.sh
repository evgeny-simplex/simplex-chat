#!/bin/bash

# Times sending and showing pictures in master's app with master's core and in this branch's app with its core,
# in one iPhone simulator, the apps alternating; each test run times 7 rounds after 2 warm-up rounds per picture.
# Usage: scripts/ci/picture-memory/measure-speed.sh <master's checkout> <output dir> <alternations>
# Both checkouts have their own core in apps/ios/Libraries.

set -euo pipefail

master=$1
out=$2
alternations=$3
branch=$PWD
mkdir -p "$out"

runtime=com.apple.CoreSimulator.SimRuntime.iOS-$(xcrun --sdk iphonesimulator --show-sdk-version | tr . -)
SIM_UDID=$(xcrun simctl create speed-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-17 "$runtime")
echo "simulator $SIM_UDID, runtime $runtime"
xcrun simctl boot "$SIM_UDID"
xcrun simctl bootstatus "$SIM_UDID" -b

cat scripts/ci/picture-memory/PictureMemoryTests.swift scripts/ci/picture-memory/PictureSpeedTests.swift scripts/ci/picture-memory/SpeedBranch.swift >> "$branch/apps/ios/SimpleX Snapshots/SnapshotTests.swift"
cat scripts/ci/picture-memory/PictureMemoryTests.swift scripts/ci/picture-memory/PictureSpeedTests.swift scripts/ci/picture-memory/SpeedMaster.swift >> "$master/apps/ios/SimpleX Snapshots/SnapshotTests.swift"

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

xcode "$branch" "$RUNNER_TEMP/derived-branch" build-for-testing -quiet -only-testing:"SimpleX Snapshots/PictureSpeedTests"
xcode "$master" "$RUNNER_TEMP/derived-master" build-for-testing -quiet -only-testing:"SimpleX Snapshots/PictureSpeedTests"

for round in $(seq 1 "$alternations"); do
  for app in master branch; do
    result="$out/speed-$app-$round"
    echo "round $round: $app"
    if (
      export TEST_RUNNER_SPEED_OUT="$result.json" TEST_RUNNER_SPEED_VARIANT="$app"
      xcode "$([ "$app" = master ] && echo "$master" || echo "$branch")" "$RUNNER_TEMP/derived-$app" \
        test-without-building -only-testing:"SimpleX Snapshots/PictureSpeedTests/testSendAndShow"
    ) < /dev/null > "$result.log" 2>&1; then
      cat "$result.json"
    else
      echo "::warning::$app round $round failed"
      tail -n 60 "$result.log"
    fi
  done
done

python3 scripts/ci/picture-memory/speed-summary.py "$out" | tee "$out/summary.md"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$out/summary.md" >> "$GITHUB_STEP_SUMMARY"
fi
