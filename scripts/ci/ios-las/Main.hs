import Control.Concurrent (threadDelay)
import Control.Exception (evaluate)
import qualified Data.ByteString as B
import System.Environment (getArgs)

main :: IO ()
main = do
  [mib, secs] <- map read <$> getArgs
  chunks <- mapM (\i -> evaluate (B.replicate (1024 * 1024) (fromIntegral i))) [1 .. mib]
  putStrLn ("live MiB: " ++ show (sum (map B.length chunks) `div` (1024 * 1024)))
  threadDelay (secs * 1000000)
  print (sum (map (fromIntegral . B.head) chunks) :: Int)
