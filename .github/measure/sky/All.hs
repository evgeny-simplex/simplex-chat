import Samples (run)
import Skylighting.Syntax (defaultSyntaxMap)
import Skylighting.Types (SyntaxMap (..))

main :: IO ()
main = run (smSyntaxes defaultSyntaxMap)
