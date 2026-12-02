#!/bin/bash

set -euo pipefail

sim=$1
fixtures=$(cd "$(dirname "$0")/../../../tests/fixtures" && pwd)
xcrun simctl addmedia "$sim" "$fixtures/test.jpg" "$fixtures/logo-large-rgba.png"
xcrun simctl launch "$sim" com.apple.DocumentsApp || true
sleep 10
storage=$(find "$HOME/Library/Developer/CoreSimulator/Devices/$sim/data/Containers/Shared/AppGroup" -maxdepth 2 -type d -name 'File Provider Storage' 2> /dev/null | head -n 1 || true)
if [ -n "$storage" ]; then
  cp "$fixtures/test.pdf" "$storage/"
  echo "test.pdf is in $storage"
else
  echo "no File Provider Storage in the simulator $sim: the Files picker has no test.pdf"
fi
xcrun simctl terminate "$sim" com.apple.DocumentsApp || true
xcrun simctl launch "$sim" chat.simplex.app
