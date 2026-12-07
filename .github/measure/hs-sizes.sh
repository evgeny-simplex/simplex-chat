#!/usr/bin/env bash
set -eu
cd .github/measure
echo "LINES CodeTokens.hs $(wc -l < CodeTokens.hs)"
ghc --version
for opt in -O1 -O2; do
  out=$PWD/build$opt
  mkdir -p "$out"
  start=$(python3 -c 'import time; print(time.time())')
  ghc "$opt" -c CodeTokens.hs -odir "$out" -hidir "$out"
  secs=$(python3 -c "import time; print(round(time.time() - $start, 2))")
  obj=$out/CodeTokens.o
  cp "$obj" "$obj.stripped"
  strip --strip-debug "$obj.stripped"
  echo "HASKELL $opt code+data=$(size "$obj" | awk 'NR==2 {print $1 + $2}') object=$(wc -c < "$obj") stripped=$(wc -c < "$obj.stripped") gzip9=$(gzip -9 -c "$obj.stripped" | wc -c) seconds=$secs"
done
cat > Check.hs <<'EOF'
{-# LANGUAGE OverloadedStrings #-}
import CodeTokens
import qualified Data.Text as T
import qualified Data.Text.IO as T

main :: IO ()
main = mapM_ check
  [ (Haskell, "-- the language\nfenceLanguage :: Text -> Maybe Text\nfenceLanguage t = do\n  guard $ \"```\" `T.isPrefixOf` t\n  listToMaybe $ T.words (T.drop 3 t)\n  let x' = 'c' {- a {- nested -} comment -} 42")
  , (TypeScript, "// answer\nconst parts = textParts(text).map((p, i) => ({text: p, priority: i === 0 ? 1 : -1}))\nawait this.post(parts, \"answer\")")
  , (Shell, "# run tests\ncabal test --test-options=\"-m markdown\" # again\necho $HOME 2>&1")
  , (Diff, "@@ -4 +4 @@\n-  guard old\n+  guard new\n context")
  , (Kotlin, "val s = \"\"\"multi\nline\"\"\" // note\nfun f(x: Int): String = \"n=$x\"")
  ]
  where
    check (lang, code) = do
      print lang
      mapM_ (\(a, b, c) -> T.putStrLn $ T.pack (show c) <> ": " <> T.take (b - a) (T.drop a code)) (codeTokens lang code)
EOF
mkdir -p check
echo "CHECK tokens of sample code"
ghc -O1 Check.hs CodeTokens.hs -odir check -hidir check -o check/check
./check/check
