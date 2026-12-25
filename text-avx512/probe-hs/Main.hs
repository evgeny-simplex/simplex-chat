import Foreign.C.Types (CBool (..))
import System.IO (BufferMode (..), hSetBuffering, stdout)
import qualified Data.Text as T

foreign import ccall unsafe "has_avx512_vl_bw" hasAvx512VlBw :: IO CBool

sample :: T.Text
sample = T.replicate 1000 (T.pack "a\233\8364\128512")
{-# NOINLINE sample #-}

main :: IO ()
main = do
  hSetBuffering stdout NoBuffering
  selected <- hasAvx512VlBw
  putStrLn $ "has_avx512_vl_bw=" ++ show selected
  putStrLn $ "length=" ++ show (T.length sample) ++ " (expected 4000)"
  putStrLn $ "take 2501=" ++ show (T.length (T.take 2501 sample)) ++ " (expected 2501)"
  putStrLn $ "drop 1234=" ++ show (T.length (T.drop 1234 sample)) ++ " (expected 2766)"
