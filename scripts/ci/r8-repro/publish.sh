#!/bin/bash
set -euo pipefail

dir=$1
commit=$(gh api "repos/$GITHUB_REPOSITORY/commits/$TAG" --jq .sha)
run_url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
notes=$RUNNER_TEMP/notes.md

{
  echo "Test build of https://github.com/simplex-chat/simplex-chat/pull/8712 at $commit, not a release."
  echo "The APKs are built as scripts/simplex-chat-reproduce-builds-android.sh builds them and signed with a test key made in $run_url."
  echo
  echo "Signing certificate SHA-256: \`$FINGERPRINT\`"
  echo
  echo '```sh'
  echo "./scripts/simplex-chat-reproduce-builds-android.sh $TAG ${GITHUB_REPOSITORY%%/*} $FINGERPRINT"
  echo '```'
  echo
  echo '| APK | sha256 |'
  echo '|---|---|'
  for arch in aarch64 armv7a; do
    echo "| simplex-$arch.apk | \`$(sha256sum "$dir/simplex-$arch.apk" | awk '{print $1}')\` |"
  done
} > "$notes"
cat "$notes"

gh release create "$TAG" --repo "$GITHUB_REPOSITORY" --verify-tag --draft --prerelease \
  --title "$TAG: identical code folding reproducibility test" --notes-file "$notes"
gh release upload "$TAG" --repo "$GITHUB_REPOSITORY" "$dir/simplex-aarch64.apk" "$dir/simplex-armv7a.apk"
gh release edit "$TAG" --repo "$GITHUB_REPOSITORY" --draft=false
gh release view "$TAG" --repo "$GITHUB_REPOSITORY" --json url,tagName,isDraft,isPrerelease,assets \
  --jq '.url, .tagName, .isDraft, .isPrerelease, (.assets[] | .name + " " + (.size | tostring))'
