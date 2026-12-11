#!/usr/bin/env bash
set -eu
cd .github/measure
ghc --version
for module in CodeTokens CodeGeneric; do
  echo "LINES $module.hs $(wc -l < $module.hs)"
  for opt in -O1 -O2; do
    out=$PWD/build$opt
    mkdir -p "$out"
    start=$(python3 -c 'import time; print(time.time())')
    ghc "$opt" -c $module.hs -odir "$out" -hidir "$out"
    secs=$(python3 -c "import time; print(round(time.time() - $start, 2))")
    obj=$out/$module.o
    cp "$obj" "$obj.stripped"
    strip --strip-debug "$obj.stripped"
    echo "HASKELL $module $opt code+data=$(size "$obj" | awk 'NR==2 {print $1 + $2}') object=$(wc -c < "$obj") stripped=$(wc -c < "$obj.stripped") gzip9=$(gzip -9 -c "$obj.stripped" | wc -c) seconds=$secs"
  done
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
cat > CheckGeneric.hs <<'EOF'
{-# LANGUAGE OverloadedStrings #-}
import CodeGeneric
import Control.Exception (evaluate)
import qualified Data.Text as T
import qualified Data.Text.IO as T
import System.CPUTime (getCPUTime)

samples :: [T.Text]
samples =
  [ "cabal test --test-options=\"-m markdown\" # run them\n# a comment\n#2 output line\n--config x\n-- a note\nls src/*.ts"
  , "foo /* a\nb */ bar\nurl https://x.y // c\nci'' <- f ci' x\necho 'it''s' \"a\\\"b\"\n#!/bin/sh"
  , "Finished in 0.2341 seconds\n412 examples, 0 failures\nJSON field    \"anyUser\": true"
  ]

main :: IO ()
main = do
  mapM_ check samples
  let corpus = concat (replicate 2000 samples)
  start <- getCPUTime
  n <- evaluate (sum (map (length . genericTokens) corpus))
  end <- getCPUTime
  putStrLn $ "TIME " <> show (length corpus) <> " blocks, " <> show n <> " tokens, " <> show (fromIntegral (end - start) / 1e9 / fromIntegral (length corpus) :: Double) <> " ms per block"
  where
    check code = do
      putStrLn "--"
      mapM_ (\(a, b, c) -> T.putStrLn $ T.pack (show (a, b, c)) <> " " <> T.take (b - a) (T.drop a code)) (genericTokens code)
EOF
mkdir -p check-generic
echo "CHECK generic tokens"
ghc -O1 CheckGeneric.hs CodeGeneric.hs -odir check-generic -hidir check-generic -o check-generic/check
./check-generic/check
