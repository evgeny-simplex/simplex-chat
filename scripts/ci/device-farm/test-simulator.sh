#!/bin/bash

set -euo pipefail

derived=$1
out=$2
mkdir -p "$out"

xcrun simctl list runtimes
read -r runtime device_type < <(xcrun simctl list runtimes --json | python3 -c '
import json, sys
runtimes = [r for r in json.load(sys.stdin)["runtimes"] if r["platform"] == "iOS" and r["isAvailable"]]
runtime = min(runtimes, key=lambda r: [int(x) for x in r["version"].split(".")])
print(runtime["identifier"], next(t["identifier"] for t in runtime["supportedDeviceTypes"] if t["productFamily"] == "iPhone"))')
echo "simulator: $device_type, $runtime"
udid=$(xcrun simctl create share-memory "$device_type" "$runtime")
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid"

set +e
xcodebuild test-without-building \
  -xctestrun "$(ls "$derived"/Build/Products/*.xctestrun)" \
  -destination "id=$udid" \
  -resultBundlePath "$out/share-memory.xcresult" 2>&1 | tee "$out/xcodebuild.log"
status=${PIPESTATUS[0]}
set -e

xcrun simctl spawn "$udid" log show --last 30m --style compact --predicate 'eventMessage CONTAINS "SXMEASURE"' > "$out/simulator-log.txt" || true
xcrun xcresulttool export attachments --path "$out/share-memory.xcresult" --output-path "$out/attachments" || true
grep SXMEASURE "$out/xcodebuild.log" > "$out/measure.txt" || true
cat "$out/measure.txt"
exit "$status"
