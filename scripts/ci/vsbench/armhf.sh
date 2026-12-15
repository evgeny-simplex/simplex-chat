#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1" "$2"
work=$(cd "$1" && pwd)
results=$(cd "$2" && pwd)
export DEBIAN_FRONTEND=noninteractive
apt-get update > /dev/null
apt-get install -y --no-install-recommends ca-certificates curl xz-utils make gcc libc6-dev libgmp-dev libffi-dev \
  libtinfo-dev llvm-12 file > /dev/null
ln -sf /usr/lib/llvm-12/bin/llc /usr/local/bin/llc
ln -sf /usr/lib/llvm-12/bin/opt /usr/local/bin/opt
echo "container: $(uname -m), $(nproc) CPUs"
curl -fsSL --retry 3 -o "$work/ghc.tar.xz" https://downloads.haskell.org/~ghc/8.10.7/ghc-8.10.7-armv7-deb10-linux.tar.xz
echo "3949c31bdf7d3b4afb765ea8246bca4ca9707c5d988d9961a244f0da100956a2  $work/ghc.tar.xz" | sha256sum -c -
tar -xf "$work/ghc.tar.xz" -C "$work"
rm "$work/ghc.tar.xz"
(
  cd "$work"/ghc-8.10.7*
  ./configure --prefix=/opt/ghc LLC=/usr/lib/llvm-12/bin/llc OPT=/usr/lib/llvm-12/bin/opt > "$work/ghc-configure.log"
  make install > "$work/ghc-install.log"
)
export PATH=/opt/ghc/bin:$PATH
"$here/hs.sh" -O1 "$work/hs" "$work/vsbench-hs"
file "$work/vsbench-hs"
"$work/vsbench-hs" hs time "$results/$3-hs-time" "$4" "$5" "$6" "$7" - -A64m -H64m -xn -T
"$work/vsbench-hs" hs mem "$results/$3-hs-mem" "$4" "$5" "$8" "$9" - -A64m -H64m -T
"$work/vsbench-hs" hs encode "$results/$3-hs-encode" "$4" "$5" "$8" "$9" - -A64m -H64m -xn -T
