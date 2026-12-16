{-# LANGUAGE OverloadedStrings #-}

import qualified Data.Map as M
import Samples (run)
import qualified Skylighting.Syntax.Alert as Alert
import qualified Skylighting.Syntax.Bash as Bash
import qualified Skylighting.Syntax.Comments as Comments
import qualified Skylighting.Syntax.Diff as Diff
import qualified Skylighting.Syntax.Doxygen as Doxygen
import qualified Skylighting.Syntax.Hamlet as Hamlet
import qualified Skylighting.Syntax.Haskell as Haskell
import qualified Skylighting.Syntax.Javascript as Javascript
import qualified Skylighting.Syntax.Json as Json
import qualified Skylighting.Syntax.Kotlin as Kotlin
import qualified Skylighting.Syntax.Modelines as Modelines
import qualified Skylighting.Syntax.Rest as Rest
import qualified Skylighting.Syntax.SpdxComments as SpdxComments
import qualified Skylighting.Syntax.Swift as Swift
import qualified Skylighting.Syntax.Typescript as Typescript
import qualified Skylighting.Syntax.Yaml as Yaml

main :: IO ()
main =
  run $
    M.fromList
      [ ("Alerts", Alert.syntax),
        ("Bash", Bash.syntax),
        ("Comments", Comments.syntax),
        ("Diff", Diff.syntax),
        ("Doxygen", Doxygen.syntax),
        ("Hamlet", Hamlet.syntax),
        ("Haskell", Haskell.syntax),
        ("JavaScript", Javascript.syntax),
        ("JSON", Json.syntax),
        ("Kotlin", Kotlin.syntax),
        ("Modelines", Modelines.syntax),
        ("reStructuredText", Rest.syntax),
        ("SPDX-Comments", SpdxComments.syntax),
        ("Swift", Swift.syntax),
        ("TypeScript", Typescript.syntax),
        ("YAML", Yaml.syntax)
      ]
