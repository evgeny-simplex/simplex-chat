#!/bin/bash

# Measures this branch's app against master's app in one new iPhone simulator, each test run in a fresh app container,
# the runs of each round alternating: memory and scroll steps over a chat of 200 received pictures, with the branch's
# preview cache as built and with the limits of BENCH_PREVIEW_CACHE_MIB (0: master's count of 1000 only), and the time and
# memory of preparing each PNG of a directory as the share extension prepares a shared picture.
# Writes summary.md to the output directory and to the job summary.
# Usage: scripts/ci/ios-sim/picture-bench.sh <master's checkout> <branch's derived data> <output dir> <rounds> <PNG dir>
# Both checkouts have their core library in apps/ios/Libraries.

set -euo pipefail

master=$1
derived=$2
out=$3
rounds=$4
pictures=$5
branch=$PWD
mkdir -p "$out"

runtime=com.apple.CoreSimulator.SimRuntime.iOS-$(xcrun --sdk iphonesimulator --show-sdk-version | tr . -)
xcrun simctl shutdown all
sim=$(xcrun simctl create bench-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-17 "$runtime")
echo "simulator $sim, runtime $runtime"
xcrun simctl boot "$sim"
xcrun simctl bootstatus "$sim" -b

harness=$branch/scripts/ci/ios-sim/picture-bench
for checkout in "$branch" "$master"; do
  cat "$harness/PictureBenchTests.swift" >> "$checkout/apps/ios/SimpleX Snapshots/SnapshotTests.swift"
done
cat "$harness/branch.swift" >> "$branch/apps/ios/SimpleX Snapshots/SnapshotTests.swift"
cat "$harness/master.swift" >> "$master/apps/ios/SimpleX Snapshots/SnapshotTests.swift"

checkout_of() {
  if [ "$1" = master ]; then echo "$master"; else echo "$branch"; fi
}

derived_data_of() {
  if [ "$1" = master ]; then echo "$RUNNER_TEMP/DerivedData-master"; else echo "$derived"; fi
}

xcode() {
  local app=$1
  shift
  (
    cd "$(checkout_of "$app")"
    xcodebuild "$@" \
      -project apps/ios/SimpleX.xcodeproj \
      -scheme "SimpleX (iOS)" \
      -configuration Debug \
      -derivedDataPath "$(derived_data_of "$app")" \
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

for app in branch master; do
  if ! xcode "$app" build-for-testing -quiet -destination "generic/platform=iOS Simulator" \
    -only-testing:"SimpleX Snapshots/PictureBenchTests" > "$out/build-$app.log" 2>&1; then
    grep -n -E "error:|BUILD FAILED|failed with" "$out/build-$app.log" | head -n 100
    exit 1
  fi
done

# the app and the app group's container, which holds its database, emptied before each run
wipe() {
  local group
  for group in $(xcrun simctl get_app_container "$sim" chat.simplex.app groups 2> /dev/null | awk '{print $2}'); do
    [ -d "$group" ] || continue
    find "$group" -mindepth 1 -maxdepth 1 ! -name .com.apple.mobile_container_manager.metadata.plist -exec rm -rf {} +
  done
  xcrun simctl uninstall "$sim" chat.simplex.app || true
}

# name, app, test, preview cache limit in MiB or -, files received (1) or not (0), or -
variants='master master testScroll - 0
branch-64 branch testScroll - 0
branch-128 branch testScroll 128 0
branch-count branch testScroll 0 0
master master testScroll - 1
branch-64 branch testScroll - 1
branch-128 branch testScroll 128 1
branch-count branch testScroll 0 1
master master testSharedPictures - -
branch branch testSharedPictures - -'

status=0
for round in $(seq 1 "$rounds"); do
  while read -r name app test cache loaded; do
    result="$out/$test-$name-$loaded-$round"
    echo "round $round: $test $name $loaded"
    wipe
    if (
      export TEST_RUNNER_BENCH_OUT="$result.json" TEST_RUNNER_BENCH_VARIANT="$name" TEST_RUNNER_BENCH_ITEMS=200 TEST_RUNNER_BENCH_PICTURES="$pictures"
      [ "$cache" = - ] || export TEST_RUNNER_BENCH_PREVIEW_CACHE_MIB="$cache"
      [ "$loaded" = - ] || export TEST_RUNNER_BENCH_LOADED="$loaded"
      xcode "$app" test-without-building -destination "id=$sim" -testLanguage en -testRegion US -collect-test-diagnostics never \
        -only-testing:"SimpleX Snapshots/PictureBenchTests/$test"
    ) < /dev/null > "$result.log" 2>&1; then
      cat "$result.json"
    else
      status=1
      echo "::warning::$test $name $loaded round $round failed"
      tail -n 60 "$result.log"
    fi
  done <<< "$variants"
done

python3 "$branch/scripts/ci/ios-sim/picture-bench.py" "$out" "$pictures" | tee "$out/summary.md"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$out/summary.md" >> "$GITHUB_STEP_SUMMARY"
fi
exit "$status"
