import Control.Monad
import Data.IORef
import qualified Data.Map.Strict as M
import System.Exit
import System.IO.Unsafe
import System.Mem

table :: M.Map Int String
table = M.fromList [(i, show i) | i <- [1 .. 20000]]
{-# NOINLINE table #-}

squares :: [Int]
squares = map (\i -> i * i) [1 .. 20000]
{-# NOINLINE squares #-}

later :: M.Map Int Int
later = M.fromList [(i, i + 1) | i <- [1 .. 20000]]
{-# NOINLINE later #-}

state :: IORef (M.Map Int [Int])
state = unsafePerformIO (newIORef M.empty)
{-# NOINLINE state #-}

check :: String -> Bool -> IO ()
check what ok = unless ok $ putStrLn ("FAIL " <> what) >> exitFailure

main :: IO ()
main = do
  check "table" (M.size table == 20000)
  forM_ [1 .. 60 :: Int] $ \n -> do
    modifyIORef' state (M.insert n [n .. n + 100])
    when (n == 30) $ check "later" (sum (M.elems later) == sum [2 .. 20001])
    let garbage = length (show [n .. n + 20000])
    garbage `seq` performMajorGC
    check "table values" (all (\(k, v) -> show k == v) (M.toList table))
    check "squares" (sum squares == sum [i * i | i <- [1 .. 20000]])
    s <- readIORef state
    check "state" (M.size s == n && all (\(k, v) -> v == [k .. k + 100]) (M.toList s))
  putStrLn "OK"
