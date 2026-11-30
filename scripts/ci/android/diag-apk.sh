#!/bin/bash

set -euo pipefail

if [ $# -lt 3 ] || [ $# -gt 4 ] || { [ $# -eq 4 ] && [ "$4" != diag ]; }; then
  echo "usage: $0 <apk> <arm64-v8a|armeabi-v7a> <out apk> [diag]"
  exit 1
fi
apk=$1
abi=$2
out_apk=$3
diag=${4:-}
here=$(cd "$(dirname "$0")" && pwd)
src=$here/../../../apps/multiplatform/common/src/commonMain/cpp/android
work=$(mktemp -d)
ndk=${ANDROID_NDK_LATEST_HOME:?}
clang=$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/clang
tools=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -n 1)
echo "ndk $ndk, build tools $tools"
case "$abi" in
  arm64-v8a) target=aarch64-linux-android26 ;;
  armeabi-v7a) target=armv7a-linux-androideabi26 ;;
  *)
    echo "error: unknown ABI \"$abi\""
    exit 1
    ;;
esac

mkdir -p "$work/libs"
for lib in libsimplex.so libsupport.so; do
  unzip -p "$apk" "lib/$abi/$lib" > "$work/libs/$lib"
done
flags=(--target=$target -O2 -g0 -fPIC)
objects=("$work/simplex-api.o")
if [ "$diag" = diag ]; then
  "$clang" "${flags[@]}" -Dhs_init_with_rtsopts=diag_hs_init_with_rtsopts -c -o "$work/simplex-api.o" "$src/simplex-api.c"
  "$clang" "${flags[@]}" -c -o "$work/arm64-diag.o" "$here/arm64-diag.c"
  objects+=("$work/arm64-diag.o")
else
  "$clang" "${flags[@]}" -c -o "$work/simplex-api.o" "$src/simplex-api.c"
fi
"$clang" "${flags[@]}" -shared -L"$work/libs" -Wl,-soname,libapp-lib.so -Wl,-z,max-page-size=16384 -Wl,--build-id=none \
  -o "$work/libapp-lib.so" "${objects[@]}" -lsimplex -lsupport -llog
"$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf" -d "$work/libapp-lib.so" | grep -E 'NEEDED|SONAME'
"$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strings" "$work/libapp-lib.so" | grep -E '^-(A|H|x)' || true

python3 -I - "$apk" "$work/libapp-lib.so" "$work/unsigned.apk" "lib/$abi/libapp-lib.so" << 'EOF'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as src, zipfile.ZipFile(sys.argv[3], "w") as dst:
    for info in src.infolist():
        if info.filename.startswith("META-INF/"):
            continue
        data = src.read(info.filename)
        if info.filename == sys.argv[4]:
            data = open(sys.argv[2], "rb").read()
        out = zipfile.ZipInfo(info.filename, info.date_time)
        out.compress_type = info.compress_type
        out.external_attr = info.external_attr
        dst.writestr(out, data)
EOF
"$tools/zipalign" -f -P 16 4 "$work/unsigned.apk" "$work/aligned.apk" || "$tools/zipalign" -f -p 4 "$work/unsigned.apk" "$work/aligned.apk"
keytool -genkeypair -keystore "$work/diag.keystore" -storepass android -keypass android -alias diag \
  -keyalg RSA -keysize 2048 -validity 1000 -dname "CN=diag" > /dev/null 2>&1
mkdir -p "$(dirname "$out_apk")"
"$tools/apksigner" sign --ks "$work/diag.keystore" --ks-pass pass:android --key-pass pass:android --out "$out_apk" "$work/aligned.apk"
"$tools/apksigner" verify "$out_apk"
rm -rf "$work"
ls -la "$out_apk"
