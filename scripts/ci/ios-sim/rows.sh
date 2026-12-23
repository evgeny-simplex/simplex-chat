#!/bin/bash

set -euo pipefail

derived=$1
rows=$2
mkdir -p "$rows"
gh run download "$ROWS_RUN" -R "$GITHUB_REPOSITORY" -n jpeg-rows -D "$rows"
ls "$rows/pictures"

xcode=(
  -project apps/ios/SimpleX.xcodeproj
  -scheme "SimpleX (iOS)"
  -configuration Debug
  -derivedDataPath "$derived"
  -onlyUsePackageVersionsFromResolvedFile
  -skipPackagePluginValidation
  -skipMacroValidation
  ARCHS=arm64
  CODE_SIGN_STYLE=Manual
  CODE_SIGN_IDENTITY=-
  DEVELOPMENT_TEAM=
  PROVISIONING_PROFILE_SPECIFIER=
)

read -ra sims <<< "$SIM_UDID"
TEST_RUNNER_ROWS_DIR="$rows" xcodebuild test-without-building -testLanguage en -testRegion US -collect-test-diagnostics never -destination "id=${sims[0]}" \
  "${xcode[@]}" -only-testing:"SimpleX Snapshots/SnapshotTests/testRowsOfPhotosAsTheScreenShowsThem" 2>&1 | tee "$rows/rows.log"
grep "ROWS |" "$rows/rows.log"
ls "$rows/shots"
