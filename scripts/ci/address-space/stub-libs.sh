#!/bin/sh

set -eu

sdk=$1
case "$sdk" in
  iphoneos) out_dir=apps/ios/Libraries/ios; target=-miphoneos-version-min=15.0 ;;
  iphonesimulator) out_dir=apps/ios/Libraries/sim; target=-mios-simulator-version-min=15.0 ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

sed -n 's/^extern [^(]*[ *]\([a-z_]*\)(.*/\1/p' apps/ios/SimpleXChat/SimpleX.h apps/ios/SimpleXChat/hs_init.c \
    | sort -u | sed -E -e 's/^(chat_migrate_init|chat_migrate_init_key)$/void *calloc(unsigned long, unsigned long); char *\1(void) { return calloc(1, 1); }/' -e t -e 's/.*/void &(void) {}/' > "$tmp/stubs.c"
wc -l "$tmp/stubs.c"

xcrun --sdk "$sdk" clang -arch arm64 "$target" -c "$tmp/stubs.c" -o "$tmp/stubs.o"
xcrun ar rcs "$tmp/libstubs.a" "$tmp/stubs.o"

libs=$(sed -n 's/.*isa = PBXFileReference; lastKnownFileType = archive\.ar; path = "\{0,1\}\(lib[^";]*\.a\)"\{0,1\};.*/\1/p' apps/ios/SimpleX.xcodeproj/project.pbxproj)
mkdir -p "$out_dir"
echo "$libs" | while IFS= read -r lib; do
  cp "$tmp/libstubs.a" "$out_dir/$lib"
  echo "$out_dir/$lib"
done
