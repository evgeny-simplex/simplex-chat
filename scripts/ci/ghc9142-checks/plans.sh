#!/bin/bash

set -euo pipefail

mkdir -p "$1"
out=$(cd "$1" && pwd)
cp scripts/cabal.project.local.linux cabal.project.local
configs=(exe client tests postgres)

for ghc in 9.14.1 9.14.2; do
  for config in "${configs[@]}"; do
    case $config in
      exe) args=(exe:simplex-chat) ;;
      client) args=(--constraint 'simplexmq +client_library' --constraint 'simplex-chat +client_library' lib:simplex-chat) ;;
      tests) args=(--enable-tests) ;;
      postgres) args=(--enable-tests --constraint 'simplexmq +client_postgres' --constraint 'simplex-chat +client_postgres') ;;
    esac
    echo "::group::$config, GHC $ghc"
    if ! cabal build --dry-run -w "ghc-$ghc" "${args[@]}" > "$out/dry-$config-$ghc.txt" 2>&1; then
      cat "$out/dry-$config-$ghc.txt"
      exit 1
    fi
    tail -n 5 "$out/dry-$config-$ghc.txt"
    cp dist-newstyle/cache/plan.json "$out/plan-$config-$ghc.json"
    if [ "$config" = exe ]; then
      cabal-plan license-report simplex-chat:exe:simplex-chat > "$out/HASKELL-$ghc.md" 2> "$out/license-report-$ghc.err"
      cat "$out/license-report-$ghc.err"
    fi
    echo "::endgroup::"
  done
done

python3 scripts/ci/ghc9142-checks/compare-plans.py "$out" "${configs[@]}" | tee "$out/summary.txt"
echo "::group::license report, GHC 9.14.1 -> 9.14.2"
diff -u "$out/HASKELL-9.14.1.md" "$out/HASKELL-9.14.2.md" > "$out/HASKELL.diff" || [ $? -eq 1 ]
cat "$out/HASKELL.diff"
echo "::endgroup::"
