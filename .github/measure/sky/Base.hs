import qualified Data.Text as T
import SampleText (samples)

main :: IO ()
main = mapM_ (\(name, code) -> putStrLn (T.unpack name <> " " <> show (length (T.words code)))) samples
