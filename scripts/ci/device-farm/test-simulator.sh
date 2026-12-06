#!/bin/bash

set -euo pipefail

derived=$1
mkdir -p "$2"
out=$(cd "$2" && pwd)
xctestrun=$(ls "$derived"/Build/Products/*.xctestrun)
status=0

xcrun simctl list runtimes
while read -r runtime device_type <&3; do
  dir=$out/${runtime##*.}
  mkdir -p "$dir"
  echo "simulator: $device_type, $runtime"
  udid=$(xcrun simctl create "share-memory-${runtime##*.}" "$device_type" "$runtime")
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid"

  set +e
  xcodebuild test-without-building \
    -xctestrun "$xctestrun" \
    -destination "id=$udid" \
    -resultBundlePath "$dir/share-memory.xcresult" 2>&1 | tee "$dir/xcodebuild.log"
  test_status=${PIPESTATUS[0]}
  xcrun simctl spawn "$udid" log show --last 60m --style compact --predicate 'eventMessage CONTAINS "SXMEASURE"' > "$dir/syslog.txt"
  xcrun xcresulttool export attachments --path "$dir/share-memory.xcresult" --output-path "$dir/attachments"
  python3 -I scripts/ci/device-farm/parse-measure.py "$dir" --simulator | tee "$dir/measure.md"
  parse_status=${PIPESTATUS[0]}
  set -e

  echo "xcodebuild exit status $test_status, parse exit status $parse_status"
  if [ "$test_status" -ne 0 ] || [ "$parse_status" -ne 0 ]; then
    status=1
  fi
  xcrun simctl shutdown "$udid" || true
  xcrun simctl delete "$udid" || true
done 3< <(xcrun simctl list runtimes --json | python3 -I -c '
import json, sys
version = lambda v: [int(x) for x in v.split(".")]
runtimes = sorted((r for r in json.load(sys.stdin)["runtimes"] if r["platform"] == "iOS" and r["isAvailable"] and version(r["version"])[:2] <= version(sys.argv[1])[:2]), key=lambda r: version(r["version"]))
for runtime in {r["identifier"]: r for r in (runtimes[0], runtimes[-1])}.values():
    print(runtime["identifier"], next(t["identifier"] for t in runtime["supportedDeviceTypes"] if t["productFamily"] == "iPhone"))' "$(xcrun --sdk iphonesimulator --show-sdk-version)")

exit "$status"
