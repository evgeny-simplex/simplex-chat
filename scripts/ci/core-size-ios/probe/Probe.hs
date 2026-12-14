module Main (main) where

import Control.Concurrent
import Control.Exception
import Control.Monad
import qualified Data.Map.Strict as M
import ProbeLib
import System.Mem (performGC)

main :: IO ()
main = do
  sums <- forM [1 .. 40 :: Int] $ \i -> do
    let t = build 1 (i * 500)
    s <- evaluate (sumTree t)
    when (i `mod` 10 == 0) performGC
    pure s
  print (sum sums)
  letters <- countLetters 200000
  print letters
  print (M.size table, M.lookup 777 table)
  done <- newEmptyMVar
  _ <- forkIO $ do
    r <- try (evaluate (length [1 .. 100000 :: Int] `div` 0))
    putMVar done (either (\e -> show (e :: ArithException)) show r)
  takeMVar done >>= putStrLn
  performGC
  putStrLn "probe ok"
