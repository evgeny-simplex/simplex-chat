#!/bin/bash

set -euo pipefail

archives=$1
dest=$2
url=https://download.qt.io/online/qtsdkrepository/linux_x64/desktop/qt6_6121/qt6_6121/qt.qt6.6121.linux_gcc_64/6.12.1-0-202611180427

mkdir -p "$archives"

download() {
  local file=$archives/$1 sha256=$2
  if ! [ -f "$file" ] || ! echo "$sha256  $file" | sha256sum -c --quiet -; then
    curl --tlsv1.2 -fsSL "$url$1" -o "$file"
    echo "$sha256  $file" | sha256sum -c -
  fi
}

download qtbase-Linux-RHEL_9_6-GCC-Linux-RHEL_9_6-X86_64.7z 4d788ab11c38af56f0d6fead23cf6e133e5fb9c8c31ffe41bfc1df2a21c1dc39
download qtdeclarative-Linux-RHEL_9_6-GCC-Linux-RHEL_9_6-X86_64.7z f1099a9debf5c610ea4d59504dda85b62536febc62e68f47e47cb65c870f08d5
download icu-linux-Rhel8.6-x86_64.7z 5e2f2e0016e4c3264a2eb38073e65f4a39b7aea8d48424e205551b3ac44c5937

work=$(mktemp -d)
for archive in qtbase qtdeclarative; do
  7z x -y -o"$work/qt" "$archives/$archive-Linux-RHEL_9_6-GCC-Linux-RHEL_9_6-X86_64.7z" > /dev/null
done
qt=$(dirname "$(dirname "$(dirname "$(dirname "$(find "$work/qt" -path '*/lib/cmake/Qt6/Qt6Config.cmake' | head -n 1)")")")")
7z x -y -o"$work/icu" "$archives/icu-linux-Rhel8.6-x86_64.7z" > /dev/null
find "$work/icu" -name 'libicu*.so*' -exec cp -a {} "$qt/lib/" \;
rm -rf "$dest"
mv "$qt" "$dest"
du -sh "$dest"
