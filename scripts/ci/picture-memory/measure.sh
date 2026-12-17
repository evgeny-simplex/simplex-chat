#!/bin/bash

# Measures the app's memory and scroll times on a chat of 60 received pictures, master's app and this branch's app
# in the variants below, in one iPhone simulator, the variants alternating; in round 1 of a variant marked graph,
# the memory graph of the app's process at the end of the scroll, with the references to two live frames.
# Usage: scripts/ci/picture-memory/measure.sh <master's checkout> <output dir> <rounds>
# Both apps are built from apps/ios of their checkout, with the core library already in apps/ios/Libraries.

set -euo pipefail

master=$1
out=$2
rounds=$3
branch=$PWD
mkdir -p "$out"

sed -n '/^struct vm_region_submap_info_64 {/,/^};/p' "$(xcrun --sdk iphonesimulator --show-sdk-path)/usr/include/mach/vm_region.h"

runtime=com.apple.CoreSimulator.SimRuntime.iOS-$(xcrun --sdk iphonesimulator --show-sdk-version | tr . -)
SIM_UDID=$(xcrun simctl create memory-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-17 "$runtime")
echo "simulator $SIM_UDID, runtime $runtime"
xcrun simctl boot "$SIM_UDID"
xcrun simctl bootstatus "$SIM_UDID" -b

for tree in "$branch" "$master"; do
  cat scripts/ci/picture-memory/PictureMemoryTests.swift >> "$tree/apps/ios/SimpleX Snapshots/SnapshotTests.swift"
done
cat scripts/ci/picture-memory/ledger-branch.swift >> "$branch/apps/ios/SimpleX Snapshots/SnapshotTests.swift"
cat scripts/ci/picture-memory/ledger-master.swift >> "$master/apps/ios/SimpleX Snapshots/SnapshotTests.swift"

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
      ARCHS="${SIM_ARCH:-arm64}" \
      CODE_SIGN_STYLE=Manual \
      CODE_SIGN_IDENTITY=- \
      DEVELOPMENT_TEAM= \
      PROVISIONING_PROFILE_SPECIFIER=
  )
}

for app in branch master; do
  if ! xcode "$([ "$app" = master ] && echo "$master" || echo "$branch")" "$RUNNER_TEMP/derived-$app" build-for-testing -quiet \
    -only-testing:"SimpleX Snapshots/PictureMemoryTests" > "$out/build-$app.log" 2>&1; then
    grep -n -E "error:|BUILD FAILED|failed with" "$out/build-$app.log" | head -n 100
    exit 1
  fi
done

# name, app, test, PICTURE_CACHE (MiB or weak), PICTURE_VARIANT, memory graph in round 1
variants='master master testLoadedPictures - - -
branch-128 branch testLoadedPictures 128 - -
branch-128-rows64 branch testLoadedPictures 128 rowbytes -
branch-32-rows64 branch testLoadedPictures 32 rowbytes -
branch-weak-rows64 branch testLoadedPictures weak rowbytes -'

memory_graph() {
  local result=$1 test_pid=$2 graph app_pid addresses address
  graph="$RUNNER_TEMP/$(basename "$result").memgraph"
  while [ ! -f "$result.pause" ] && kill -0 "$test_pid" 2> /dev/null; do
    sleep 2
  done
  if [ ! -f "$result.pause" ]; then
    echo "::warning::the test ended without pausing for the memory graph"
    return 0
  fi
  read -r app_pid addresses < "$result.pause"
  echo "memory graph of process $app_pid, frames $addresses"
  perl -e 'alarm shift; exec @ARGV' 900 leaks --outputGraph "$graph" "$app_pid" > "$result.leaks.txt" 2>&1 || true
  if [ ! -s "$graph" ]; then
    tail -n 20 "$result.leaks.txt"
    perl -e 'alarm shift; exec @ARGV' 900 sudo leaks --outputGraph "$graph" "$app_pid" > "$result.leaks-sudo.txt" 2>&1 || true
    sudo chown "$(id -un)" "$graph" || true
  fi
  if [ -s "$graph" ]; then
    ls -l "$graph"
    for address in $addresses; do
      perl -e 'alarm shift; exec @ARGV' 600 leaks --traceTree "$address" "$graph" > "$result.trace-$address.txt" 2>&1 || true
      echo "trace tree of frame $address:"
      head -n 200 "$result.trace-$address.txt"
    done
  else
    echo "::warning::leaks wrote no memory graph"
    tail -n 20 "$result.leaks-sudo.txt" || true
    leaks --help 2>&1 | head -n 80 || true
  fi
  touch "$result.resume"
}

for round in $(seq 1 "$rounds"); do
  while read -r name app test picture variant graph; do
    result="$out/$test-$name-$round"
    echo "round $round: $test $name"
    (
      export TEST_RUNNER_MEMORY_OUT="$result.json" TEST_RUNNER_MEMORY_VARIANT="$name"
      [ "$picture" = - ] || export TEST_RUNNER_PICTURE_CACHE="$picture"
      [ "$variant" = - ] || export TEST_RUNNER_PICTURE_VARIANT="$variant"
      if [ "$graph" = graph ] && [ "$round" = 1 ]; then
        export TEST_RUNNER_MEMORY_GRAPH="$result"
      fi
      xcode "$([ "$app" = master ] && echo "$master" || echo "$branch")" "$RUNNER_TEMP/derived-$app" \
        test-without-building -only-testing:"SimpleX Snapshots/PictureMemoryTests/$test"
    ) < /dev/null > "$result.log" 2>&1 &
    test_pid=$!
    if [ "$graph" = graph ] && [ "$round" = 1 ]; then
      memory_graph "$result" "$test_pid" < /dev/null
    fi
    if wait "$test_pid"; then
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
