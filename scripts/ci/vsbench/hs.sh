#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
warnings=(-Weverything -Wno-missing-exported-signatures -Wno-missing-import-lists -Wno-missed-specialisations
  -Wno-all-missed-specialisations -Wno-unsafe -Wno-safe -Wno-missing-local-signatures -Wno-missing-kind-signatures
  -Wno-missing-deriving-strategies -Wno-monomorphism-restriction -Wno-prepositive-qualified-module -Wno-unused-packages
  -Wno-implicit-prelude -Wno-missing-safe-haskell-mode -Wno-missing-export-lists -Wno-partial-fields
  -Wno-missing-role-annotations -Wno-missing-poly-kind-signatures -Wno-term-variable-capture -Wcompat
  -Werror=incomplete-record-updates -Werror=incomplete-patterns -Werror=missing-methods -Werror=incomplete-uni-patterns
  -Werror=tabs -Wredundant-constraints -Wincomplete-record-updates -Wunused-type-patterns -Werror=name-shadowing)
ghc --version
mkdir -p "$2" "$(dirname "$3")"
ghc "$1" -threaded -rtsopts -no-hs-main -XStrictData "${warnings[@]}" -outputdir "$2" -optc-O2 -optc-DVS_HS_LINKED \
  "$here/vsbench.c" "$root/src/Simplex/Chat/ViewStateSpike.hs" -o "$3"
