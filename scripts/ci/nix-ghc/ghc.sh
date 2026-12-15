#!/bin/bash

set -euo pipefail

usage() {
  echo "usage: $0 export <ghc derivation> <dir>" >&2
  echo "       $0 import <dir>" >&2
  exit 2
}

export_ghc() {
  local drv=$1 dir=$2
  mkdir -p "$dir"
  nix-store -qR $(nix-store -q --outputs "$drv") > "$dir/closure"
  grep -E -- '-ghc-[0-9.]+(-[a-z]+)?$' "$dir/closure" > "$dir/paths"
  grep -v -x -F -f "$dir/paths" "$dir/closure" > "$dir/references" || true
  nix path-info "$drv^out" > "$dir/ghc"
  nix-store --export $(cat "$dir/paths") > "$dir/ghc.closure"
  cat "$dir/paths"
  ls -la "$dir"
}

import_ghc() {
  local dir=$1
  nix-store -r $(cat "$dir/references") > /dev/null
  nix-store --import < "$dir/ghc.closure" > /dev/null
  cat "$dir/ghc"
}

[ $# -ge 1 ] || usage
cmd=$1
shift
case "$cmd" in
  export) [ $# -eq 2 ] || usage; export_ghc "$@" ;;
  import) [ $# -eq 1 ] || usage; import_ghc "$@" ;;
  *) usage ;;
esac
