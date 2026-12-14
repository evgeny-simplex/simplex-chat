module ProbeLib (Tree (..), build, sumTree, classify, countLetters, unusedSum, table) where

import Data.IORef
import qualified Data.Map.Strict as M

data Tree = Leaf | Node Tree !Int Tree

build :: Int -> Int -> Tree
build lo hi
  | lo > hi = Leaf
  | otherwise = let m = (lo + hi) `div` 2 in Node (build lo (m - 1)) m (build (m + 1) hi)

sumTree :: Tree -> Integer
sumTree Leaf = 0
sumTree (Node l x r) = sumTree l + fromIntegral x + sumTree r

classify :: Int -> String
classify n = case n `mod` 12 of
  0 -> "zero"
  1 -> "one"
  2 -> "two"
  3 -> "three"
  4 -> "four"
  5 -> "five"
  6 -> "six"
  7 -> "seven"
  8 -> "eight"
  9 -> "nine"
  10 -> "ten"
  _ -> "eleven"
{-# NOINLINE classify #-}

countLetters :: Int -> IO Int
countLetters n = do
  r <- newIORef 0
  mapM_ (\i -> modifyIORef' r (+ length (classify i))) [1 .. n]
  readIORef r

unusedSum :: Int -> Int
unusedSum n = sum [length (show (x * n)) + length (classify x) | x <- [1 .. n]]
{-# NOINLINE unusedSum #-}

table :: M.Map Int String
table = M.fromList [(i, classify i ++ show i) | i <- [1 .. 1000]]
{-# NOINLINE table #-}
