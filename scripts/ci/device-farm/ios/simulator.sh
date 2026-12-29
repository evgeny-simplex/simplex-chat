#!/bin/bash

set -euo pipefail

if [ $# -ne 2 ] || [ -z "${PICTURE_EXPERIMENT_OPERATIONS:-}" ]; then
  echo "usage: PICTURE_EXPERIMENT_OPERATIONS=<operations> $0 <derived data> <output directory>" >&2
  exit 2
fi
derived=$1
mkdir -p "$2"
out=$(cd "$2" && pwd)
xctestrun=$(ls "$derived"/Build/Products/*.xctestrun)
runtime=com.apple.CoreSimulator.SimRuntime.iOS-$(xcrun --sdk iphonesimulator --show-sdk-version | tr . -)
udid=$(xcrun simctl create picture-experiment com.apple.CoreSimulator.SimDeviceType.iPhone-17 "$runtime")
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b > /dev/null

export TEST_RUNNER_PICTURE_EXPERIMENT_OPERATIONS=$PICTURE_EXPERIMENT_OPERATIONS
export TEST_RUNNER_PICTURE_EXPERIMENT_CONDITIONS=${PICTURE_EXPERIMENT_CONDITIONS:-main,background}
export TEST_RUNNER_PICTURE_EXPERIMENT_SEED=${PICTURE_EXPERIMENT_SEED:-1}
export TEST_RUNNER_PICTURE_EXPERIMENT_REPEAT=${PICTURE_EXPERIMENT_REPEAT:-0.05}
export TEST_RUNNER_PICTURE_EXPERIMENT_MEMORY=${PICTURE_EXPERIMENT_MEMORY:-send/webp-1280x960/master,preview/png-preview/sandbox-reuse}
export TEST_RUNNER_PICTURE_EXPERIMENT_MINUTES=${PICTURE_EXPERIMENT_MINUTES:-120}

set +e
xcodebuild test-without-building \
  -xctestrun "$xctestrun" \
  -destination "id=$udid" \
  -resultBundlePath "$out/picture-experiment.xcresult" \
  -only-testing:"Tests iOS/PictureExperimentUITests/testPictureExperiment" 2>&1 | tee "$out/xcodebuild.log"
test_status=${PIPESTATUS[0]}
set -e

grep -a 'EXPERIMENT ' "$out/xcodebuild.log" | sed 's/^.*EXPERIMENT /EXPERIMENT /' > "$out/experiment.txt" || true
xcrun xcresulttool export attachments --path "$out/picture-experiment.xcresult" --output-path "$out/attachments" || true
xcrun simctl shutdown "$udid" || true
xcrun simctl delete "$udid" || true

set +e
python3 -I scripts/ci/device-farm/ios/check-results.py "$out/experiment.txt" | tee "$out/check.md"
check_status=${PIPESTATUS[0]}
set -e
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$out/check.md" >> "$GITHUB_STEP_SUMMARY"
fi
echo "xcodebuild exit status $test_status, check exit status $check_status"
if [ "$test_status" -ne 0 ] || [ "$check_status" -ne 0 ]; then
  exit 1
fi
