#!/bin/bash

# Usage: scripts/ci/hn-ghc9142/eval.sh <system> <output dir>
# Derivations of the flake's hydraJobs (GHC 9.14.1) with the haskell.nix revisions HN_BASE, HN_MERGE and HN_HEAD,
# and of the GHC 9.14.2 compilers of compilers.nix with HN_UPSTREAM, HN_MERGE and HN_HEAD.

set -uo pipefail

system=$1
out=$2
mkdir -p "$out"
here=$(cd "$(dirname "$0")" && pwd)

case $system in
  x86_64-linux) targets="native musl64 musl32 aarch64-musl mingwW64 aarch64-android armv7a-android" ;;
  *) targets="native native-small" ;;
esac

ref() {
  case $1 in
    base) echo "$HN_BASE" ;;
    upstream) echo "$HN_UPSTREAM" ;;
    merge) echo "$HN_MERGE" ;;
    head) echo "$HN_HEAD" ;;
  esac
}

compiler_drv() {
  nix eval --impure --raw --expr "(import $here/compilers.nix { haskellNix = builtins.getFlake \"$(ref "$1")\"; compiler = \"$2\"; system = \"$system\"; }).$3.drvPath" 2>"$out/err.txt" || {
    tail -5 "$out/err.txt" >&2
    echo error
  }
}

same() {
  if [ "$1" = "$2" ]; then echo same; else echo different; fi
}

job_drv() {
  while read -r a r d _; do
    if [ "$a" = "$1" ] && [ "$r" = "$2" ] && [ "$d" != ghc ]; then echo "$d"; fi
  done < "$out/jobs.txt"
}

job_ghcs() {
  while read -r a r d g; do
    if [ "$a" = "$1" ] && [ "$r" = "$2" ] && [ "$d" = ghc ]; then echo "$g"; fi
  done < "$out/jobs.txt"
}

echo "::group::hydraJobs.$system with GHC 9.14.1"
nix eval --json ".#hydraJobs.$system" --apply builtins.attrNames | jq -r '.[]' > "$out/attrs.txt"
while read -r attr; do
  for rev in base merge head; do
    drv=$(nix path-info --derivation --override-input haskellNix "$(ref $rev)" ".#hydraJobs.$system.\"$attr\"" 2>"$out/err.txt" < /dev/null) || {
      tail -5 "$out/err.txt"
      drv=error
    }
    echo "$attr $rev $drv" | tee -a "$out/jobs.txt"
    if [ "$drv" != error ]; then
      nix-store -q --references "$drv" < /dev/null | grep -E -- '-ghc-[0-9.]+(-llvm)?\.drv$' | sort -u | sed "s|^|$attr $rev ghc |" | tee -a "$out/jobs.txt"
    fi
  done
done < "$out/attrs.txt"
echo "::endgroup::"

echo "::group::compilers.nix against the compilers of hydraJobs.$system, GHC 9.14.1, base"
for target in $targets; do
  drv=$(compiler_drv base ghc9141 "$target")
  if grep -q -F " base ghc $drv" "$out/jobs.txt"; then found=found; else found=absent; fi
  echo "$target $drv $found" | tee -a "$out/check.txt"
done
echo "::endgroup::"

echo "::group::GHC 9.14.2 compilers"
for rev in upstream merge head; do
  for target in $targets; do
    echo "$target $rev $(compiler_drv "$rev" ghc9142 "$target")" | tee -a "$out/compilers.txt"
  done
done
echo "::endgroup::"

{
  echo "hydraJobs.$system, GHC 9.14.1: base -> merge, merge -> head"
  while read -r attr; do
    echo "  $attr: $(same "$(job_drv "$attr" base)" "$(job_drv "$attr" merge)"), $(same "$(job_drv "$attr" merge)" "$(job_drv "$attr" head)")"
    for rev in base merge head; do
      job_ghcs "$attr" "$rev" | sed "s|^|    $rev ghc: |"
    done
  done < "$out/attrs.txt"
  echo "compilers.nix, GHC 9.14.1 at base, found among the compilers of hydraJobs:"
  sed 's/^/  /' "$out/check.txt"
  echo "GHC 9.14.2 compilers: upstream -> merge, merge -> head"
  for target in $targets; do
    upstream=$(grep "^$target upstream " "$out/compilers.txt" | cut -d' ' -f3)
    merge=$(grep "^$target merge " "$out/compilers.txt" | cut -d' ' -f3)
    head=$(grep "^$target head " "$out/compilers.txt" | cut -d' ' -f3)
    echo "  $target: $(same "$upstream" "$merge"), $(same "$merge" "$head")"
    echo "    upstream: $upstream"
    echo "    merge:    $merge"
    echo "    head:     $head"
  done
} | tee "$out/summary.txt"

for target in $targets; do
  drv=$(grep "^$target head " "$out/compilers.txt" | cut -d' ' -f3)
  [ "$drv" = error ] && continue
  echo "::group::GHC 9.14.2 $target at head: derivations to build"
  nix build --dry-run "$drv^out" > "$out/dry-$target.txt" 2>&1
  grep -E 'will be (built|fetched)' "$out/dry-$target.txt"
  grep -E '^ +/nix/store/.*\.drv$' "$out/dry-$target.txt" | sed 's|^ *||'
  echo "::endgroup::"
done
exit 0
