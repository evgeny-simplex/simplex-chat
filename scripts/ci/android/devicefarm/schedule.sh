#!/bin/bash

# Runs run.sh on one device of AWS Device Farm (us-west-2): uploads the APK, the test package and the test spec,
# schedules the run, waits for it, and downloads its files: the test spec's output, logcat and the customer
# artifacts (run.sh's out dir). Prints the run's result and device minutes. Needs the aws CLI with Device Farm access.
# With <extra data .zip>, also that zip as the run's extra data, which Device Farm extracts to the phone's external storage.
# Usage: scripts/ci/android/devicefarm/schedule.sh <project arn> <device arn> <apk> <test package .zip> <test spec .yml>
#        <run name> <out dir> [<extra data .zip>]

set -euo pipefail

project=$1
device=$2
apk=$3
package=$4
spec=$5
name=$6
mkdir -p "$7"
out=$(cd "$7" && pwd)
df() {
  aws devicefarm --region us-west-2 --output json "$@"
}

upload() {
  local file=$1 type=$2 arn url status
  read -r arn url < <(df create-upload --project-arn "$project" --name "$(basename "$file")" --type "$type" | jq -r '.upload | "\(.arn) \(.url)"')
  curl -fsS -T "$file" -H "Content-Type: application/octet-stream" "$url"
  for _ in $(seq 120); do
    status=$(df get-upload --arn "$arn" | jq -r '.upload.status')
    case "$status" in
      SUCCEEDED)
        echo "$arn"
        return 0
        ;;
      FAILED)
        df get-upload --arn "$arn" | jq -r '.upload.metadata, .upload.message' >&2
        return 1
        ;;
    esac
    sleep 10
  done
  echo "error: $(basename "$file") still $status" >&2
  return 1
}

app_arn=$(upload "$apk" ANDROID_APP)
package_arn=$(upload "$package" APPIUM_PYTHON_TEST_PACKAGE)
spec_arn=$(upload "$spec" APPIUM_PYTHON_TEST_SPEC)
configuration='{}'
if [ -n "${8:-}" ]; then
  configuration="{\"extraDataPackageArn\":\"$(upload "$8" EXTERNAL_DATA)\"}"
fi
run_arn=$(df schedule-run --project-arn "$project" --app-arn "$app_arn" --name "$name" \
  --device-selection-configuration "{\"filters\":[{\"attribute\":\"ARN\",\"operator\":\"IN\",\"values\":[\"$device\"]}],\"maxDevices\":1}" \
  --test "{\"type\":\"APPIUM_PYTHON\",\"testPackageArn\":\"$package_arn\",\"testSpecArn\":\"$spec_arn\"}" \
  --configuration "$configuration" \
  --execution-configuration "{\"jobTimeoutMinutes\":${JOB_TIMEOUT_MINUTES:-120}}" | jq -r '.run.arn')
echo "run $run_arn"
until df get-run --arn "$run_arn" | jq -e '.run.status == "COMPLETED"' > /dev/null; do
  sleep 30
done
df get-run --arn "$run_arn" | jq '.run | {name, result, status, deviceMinutes, counters, message}' | tee "$out/run.json"
df list-jobs --arn "$run_arn" | jq -r '.jobs[].arn' | while read -r job; do
  df list-artifacts --arn "$job" --type FILE | jq -r '.artifacts | to_entries[] | select(.value.type == "CUSTOMER_ARTIFACT" or .value.type == "TESTSPEC_OUTPUT" or .value.type == "DEVICE_LOG") | "\(.key) \(.value.type) \(.value.extension) \(.value.url)"' |
    while read -r n type ext url; do
      curl -fsS -o "$out/$type-$n.$ext" "$url"
    done
done
ls -la "$out"
