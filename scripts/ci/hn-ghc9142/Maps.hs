import Control.Exception (evaluate)
import qualified Data.ByteString as B
import Numeric (readHex)
import System.Environment (getArgs)

main :: IO ()
main = do
  [mib] <- map read <$> getArgs
  chunks <- mapM (\i -> evaluate (B.replicate (1024 * 1024) (fromIntegral i))) [1 .. mib]
  maps <- lines <$> readFile "/proc/self/maps"
  let large = filter ((>= 2 ^ (30 :: Int)) . regionSize) maps
  putStrLn ("live MiB: " ++ show (sum (map B.length chunks) `div` (1024 * 1024)))
  putStrLn ("regions of 1 GiB or more: " ++ show (length large))
  mapM_ putStrLn large

regionSize :: String -> Integer
regionSize l = hex end - hex start
  where
    (start, rest) = break (== '-') l
    end = takeWhile (/= ' ') (drop 1 rest)
    hex s = case readHex s of
      [(n, "")] -> n
      _ -> 0
