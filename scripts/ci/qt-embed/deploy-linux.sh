#!/bin/bash

# Lays out libsxqt.so, its QML file and image, the Fcitx 5 input method plugin and the parts of Qt they load in <dest>
# as Qt's own install is laid out (lib, plugins, qml), so that the run paths of Qt's plugins and QML modules resolve.
# Usage: scripts/ci/qt-embed/deploy-linux.sh <qt dir> <libsxqt.so> <libfcitx5platforminputcontextplugin.so> <dest>

set -euo pipefail

qt=$1
lib=$2
fcitx=$3
dest=$4
src=apps/multiplatform/common/src/commonMain/cpp/desktop/qt

rm -rf "$dest"
mkdir -p "$dest/lib" "$dest/plugins" "$dest/qml/QtQuick"
cp "$lib" "$dest/lib/"
cp "$src/chats.qml" "$dest/"
cp apps/multiplatform/desktop/src/jvmMain/resources/distribute/simplex.png "$dest/avatar.png"

for plugin in \
  platforms/libqxcb.so \
  platforminputcontexts/libibusplatforminputcontextplugin.so \
  platforminputcontexts/libcomposeplatforminputcontextplugin.so \
  xcbglintegrations/libqxcb-glx-integration.so \
  xcbglintegrations/libqxcb-egl-integration.so; do
  mkdir -p "$dest/plugins/$(dirname "$plugin")"
  cp "$qt/plugins/$plugin" "$dest/plugins/$plugin"
done
cp "$fcitx" "$dest/plugins/platforminputcontexts/"
patchelf --set-rpath '$ORIGIN/../../lib' "$dest/plugins/platforminputcontexts/$(basename "$fcitx")"
readelf -d "$dest/plugins/platforminputcontexts/$(basename "$fcitx")" | grep -E 'NEEDED|RUNPATH|RPATH'
cp -r "$qt/qml/QtQml" "$dest/qml/"
find "$qt/qml/QtQuick" -maxdepth 1 -type f -exec cp {} "$dest/qml/QtQuick/" \;

find "$dest" -name '*.so*' -type f -print0 \
  | xargs -0 -n1 env LD_LIBRARY_PATH="$qt/lib" ldd \
  | awk -v dir="$qt/lib/" 'index($3, dir) == 1 { print $3 }' \
  | sort -u \
  | while read -r path; do cp -L "$path" "$dest/lib/$(basename "$path")"; done

LD_LIBRARY_PATH="$dest/lib" ldd "$dest/lib/libsxqt.so"
find "$dest" -type f -printf '%s %P\n' | sort -k2
du -sb "$dest"
