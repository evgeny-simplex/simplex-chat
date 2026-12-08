#!/bin/bash

set -euo pipefail

src=$1
out=$2
here=$(cd "$(dirname "$0")" && pwd)
system=$(uname -m | sed 's/^arm64$/aarch64/')-darwin
job=".#hydraJobs.$system.\"$system-ios:lib:simplex-chat\""
mkdir -p "$out"
out=$(cd "$out" && pwd)
cd "$src"
git log -1 --format='source: %H %s'

drv=$(nix path-info --derivation "$job")
ghcdrv=$(nix-store -q --references "$drv" | grep -E -- '-ghc-[0-9.]+\.drv$' | head -1)
echo "job: $drv"
echo "compiler: $ghcdrv"
started=$SECONDS
if ! ghc=$(nix build --no-link --print-out-paths "$ghcdrv^out"); then
  nix log "$ghcdrv" | tail -300 || true
  exit 1
fi
echo "compiler built in $(((SECONDS - started) / 60)) min: $ghc"
"$ghc/bin/ghc" --version
grep -n keepCAFs "$(find "$ghc/lib" -path '*/include/rts/Flags.h' | head -1)"

test_dir=$RUNNER_TEMP/keep-cafs-test
mkdir -p "$test_dir"
cp "$here/keep-cafs-test.hs" "$test_dir/"
"$ghc/bin/ghc" -O0 -threaded -rtsopts -outputdir "$test_dir/o" -o "$test_dir/keep-cafs-test" "$test_dir/keep-cafs-test.hs"
{ "$test_dir/keep-cafs-test" +RTS -? -RTS 2>&1 || true; } | grep -A 2 -- --keep-cafs
for rts in "--keep-cafs" "-A256k -H512k -F0.5 -Fd0.3 -c --keep-cafs" "-A256k -H512k -F0.5 -Fd0.3 -c" "--keep-cafs -N2"; do
  echo "== +RTS $rts"
  "$test_dir/keep-cafs-test" +RTS $rts -s"$test_dir/stats.txt" -RTS
  grep -E 'Gen  [01]' "$test_dir/stats.txt"
done

nix-store -q --outputs "$ghcdrv" > "$out/paths.txt"
nix copy --to "file://$out/cache?compression=zstd" $(cat "$out/paths.txt")
echo "$ghcdrv" > "$out/ghc-drv.txt"
echo "$ghc" > "$out/ghc.txt"
du -sh "$out"
