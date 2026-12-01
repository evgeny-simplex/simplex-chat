#!/usr/bin/env bash
set -euo pipefail

out=$PWD/plans/licenses
mkdir -p "$out"

[ -f "$CABAL_DIR/config" ] || cabal user-config init
cabal update
(cd "$RUNNER_TEMP" && cabal install -w ghc-9.6.3 --installdir="$HOME/.local/bin" --overwrite-policy=always --constraint='cabal-plan +exe +license-report' cabal-plan-0.7.7.0)

git fetch -q --no-tags https://github.com/simplex-chat/simplex-chat.git master-914
git worktree add -q --detach "$RUNNER_TEMP/base" FETCH_HEAD

report() {
  local name=$1 dir=$2 ghc=$3
  echo "::group::$name: license report of exe:simplex-chat in $dir with $ghc"
  (cd "$dir" && cabal build --dry-run -w "$ghc" exe:simplex-chat)
  (cd "$dir" && "$HOME/.local/bin/cabal-plan" license-report exe:simplex-chat > "$out/$name.md" 2> "$out/$name.log")
  cat "$out/$name.log"
  cp "$dir/dist-newstyle/cache/plan.json" "$out/$name-plan.json"
  echo "::endgroup::"
}

report head "$PWD" ghc-9.14.1
report base "$RUNNER_TEMP/base" ghc-9.6.3
