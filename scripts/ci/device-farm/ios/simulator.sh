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

spec() {
  sed -n "s/^ *TEST_RUNNER_PICTURE_EXPERIMENT_$1=\([^ ]*\) .*/\1/p" scripts/ci/device-farm/ios/testspec.yml
}
export TEST_RUNNER_PICTURE_EXPERIMENT_OPERATIONS=$PICTURE_EXPERIMENT_OPERATIONS
export TEST_RUNNER_PICTURE_EXPERIMENT_CONDITIONS=${PICTURE_EXPERIMENT_CONDITIONS:-$(spec CONDITIONS)}
export TEST_RUNNER_PICTURE_EXPERIMENT_SEED=${PICTURE_EXPERIMENT_SEED:-$(spec SEED)}
export TEST_RUNNER_PICTURE_EXPERIMENT_REPEAT=${PICTURE_EXPERIMENT_REPEAT:-$(spec REPEAT)}
export TEST_RUNNER_PICTURE_EXPERIMENT_DEADLINE=${PICTURE_EXPERIMENT_DEADLINE:-$(spec DEADLINE)}
export TEST_RUNNER_PICTURE_EXPERIMENT_ENCRYPTED=${PICTURE_EXPERIMENT_ENCRYPTED:-$(spec ENCRYPTED)}
export TEST_RUNNER_PICTURE_EXPERIMENT_MEMORY=${PICTURE_EXPERIMENT_MEMORY:-$(spec MEMORY | tr , '\n' | grep -E "^(${PICTURE_EXPERIMENT_OPERATIONS//,/|})/" | paste -sd , -)}
export TEST_RUNNER_PICTURE_EXPERIMENT_MINUTES=${PICTURE_EXPERIMENT_MINUTES:-180}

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
python3 -I scripts/ci/picture-experiment.py --strict --json "$out/analysis.json" --markdown "$out/analysis.md" "$out/experiment.txt"
analysis_status=$?
set -e
if [ -n "${GITHUB_STEP_SUMMARY:-}" ] && [ -f "$out/analysis.md" ]; then
  {
    echo "Picture experiment in the simulator, with the simulator's core built at -O0: a check of the harness, not measurements."
    echo
    cat "$out/analysis.md"
  } >> "$GITHUB_STEP_SUMMARY"
fi
echo "xcodebuild exit status $test_status, analysis exit status $analysis_status"
if [ "$test_status" -ne 0 ] || [ "$analysis_status" -ne 0 ]; then
  exit 1
fi
