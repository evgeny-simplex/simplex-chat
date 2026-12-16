{-# LANGUAGE OverloadedStrings #-}

module SampleText (samples) where

import Data.Text (Text)
import qualified Data.Text as T

samples :: [(Text, Text)]
samples =
  [ ( "Haskell",
      T.unlines
        [ "-- the language",
          "fenceLanguage :: Text -> Maybe Text",
          "fenceLanguage t = do",
          "  guard $ \"```\" `T.isPrefixOf` t",
          "  listToMaybe $ T.words (T.drop 3 t)",
          "  let x' = 'c' {- a {- nested -} comment -} 42"
        ]
    ),
    ( "TypeScript",
      T.unlines
        [ "// answer",
          "const parts = textParts(text).map((p, i) => ({text: p, priority: i === 0 ? 1 : -1}))",
          "await this.post(parts, `answer ${n}`)",
          "const type = \"plain\""
        ]
    ),
    ( "Bash",
      T.unlines
        [ "# run tests",
          "cabal test --test-options=\"-m markdown\" # again",
          "echo $HOME 2>&1"
        ]
    ),
    ( "Diff",
      T.unlines
        [ "@@ -4 +4 @@",
          "-  guard old",
          "+  guard new",
          " context"
        ]
    ),
    ( "Kotlin",
      T.unlines
        [ "val s = \"\"\"multi",
          "line\"\"\" // note",
          "fun f(x: Int): String = \"n=$x\"",
          "val data = 0x1F"
        ]
    ),
    ( "JSON",
      "{\"name\": \"simplex\", \"version\": 7, \"ok\": true, \"items\": [1.5, null]}\n"
    ),
    ( "YAML",
      T.unlines
        [ "on:",
          "  push:",
          "    branches: [master]  # only master",
          "jobs:",
          "  build: {runs-on: ubuntu-24.04, timeout-minutes: 60}"
        ]
    ),
    ( "Swift",
      T.unlines
        [ "// draw the card",
          "let card = CodeCard(text: \"a \\(name)\", lines: 3)",
          "guard let x = items.first else { return nil }"
        ]
    ),
    ( "JavaScript",
      T.unlines
        [ "/** Posts the answer. */",
          "function post(text) { return fetch(`/turn/${id}`, {method: \"POST\", body: text}) }"
        ]
    )
  ]
