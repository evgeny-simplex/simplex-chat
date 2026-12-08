#!/bin/bash

# Starts a local SMP server, gives its address to a debug APK in the booted emulator, launches the app,
# and waits until the app's post-quantum exchange between two of its users logs PASS or FAIL.
# Usage: pq-exchange.sh <apk> <abi> <smp-server> <log dir>

set -euo pipefail

apk=$1 abi=$2 server=$3 dir=$4
adb=${ADB:-adb}
mkdir -p "$dir/smp/cfg" "$dir/smp/log"
export SMP_SERVER_CFG_PATH=$dir/smp/cfg SMP_SERVER_LOG_PATH=$dir/smp/log
"$server" init --yes --no-password --ip 127.0.0.1 --source-code
python3 - "$SMP_SERVER_CFG_PATH/smp-server.ini" << 'EOF'
import re, sys
path = sys.argv[1]
ini = open(path).read()
ini = re.sub(r"^port = .*$", "port = 5223", ini, flags=re.M)
ini = re.sub(r"^https = ", "# https = ", ini, flags=re.M)
open(path, "w").write(ini)
EOF
"$server" start > "$dir/smp-server.log" 2>&1 &
for _ in $(seq 60); do
  if (echo > /dev/tcp/127.0.0.1/5223) 2> /dev/null; then break; fi
  sleep 1
done
smp="smp://$(cat "$SMP_SERVER_CFG_PATH/fingerprint")@127.0.0.1:5223"
echo "server $smp"
"$adb" reverse tcp:5223 tcp:5223

"$adb" install -r -t --abi "$abi" "$apk"
pkg=$("$adb" shell pm list packages | tr -d '\r' | sed -n 's/^package://p' | grep '^chat\.simplex' | head -n 1)
echo "package $pkg"
"$adb" shell dumpsys package "$pkg" | grep -E 'primaryCpuAbi|versionName' || true
echo "$smp" > "$dir/pq-smp.txt"
"$adb" shell "run-as $pkg sh -c 'cat > pq-smp.txt'" < "$dir/pq-smp.txt"
"$adb" shell "run-as $pkg cat pq-smp.txt"

"$adb" logcat -c || true
"$adb" shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1
result=
for _ in $(seq 180); do
  result=$("$adb" logcat -d | grep -m 1 -E 'PQ-EXCHANGE: (PASS|FAIL)' || true)
  if [ -n "$result" ]; then break; fi
  sleep 10
done
"$adb" logcat -d > "$dir/logcat.txt" || true
"$adb" logcat -d -b crash > "$dir/crash.txt" || true
grep -E 'PQ-EXCHANGE|FATAL|SIGSEGV|SIGILL|AndroidRuntime|ndk_translation' "$dir/logcat.txt" | cut -c1-500 || true
echo "result: ${result:-none in 30 min}"
case $result in
  *PASS*) exit 0 ;;
  *) exit 1 ;;
esac
