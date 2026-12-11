module CodeGeneric (GenericToken (..), genericTokens) where

import Data.Char (isAlphaNum, isSpace)
import Data.List (isPrefixOf)
import Data.Text (Text)
import qualified Data.Text as T

data GenericToken = GComment | GString
  deriving (Eq, Show)

genericTokens :: Text -> [(Int, Int, GenericToken)]
genericTokens = go 0 False . T.splitOn (T.pack "\n")
  where
    go _ _ [] = []
    go pos inBlock (l : ls) =
      let s = T.unpack l
          (tokens, inBlock') = line pos inBlock s
       in tokens ++ go (pos + length s + 1) inBlock' ls

line :: Int -> Bool -> String -> ([(Int, Int, GenericToken)], Bool)
line pos0 inBlock s0
  | inBlock = closeBlock pos0 s0
  | otherwise = scan pos0 True '\n' s0
  where
    lineEnd = pos0 + length s0
    scan _ _ _ [] = ([], False)
    scan p atStart prev s@(c : cs)
      | c == '#' && ((atStart && next " \t!" cs) || (afterSpace && next " \t" cs)) = toEnd
      | "//" `isPrefixOf` s && (atStart || afterSpace) = toEnd
      | "--" `isPrefixOf` s && atStart && next " \t" (drop 2 s) = toEnd
      | "/*" `isPrefixOf` s && (atStart || afterSpace) = openBlock p (drop 2 s)
      | c == '"', Just k <- closing '"' cs = quoted k
      | c == '\'' && not (isAlphaNum prev), Just k <- closing '\'' cs = quoted k
      | otherwise = scan (p + 1) (atStart && isSpace c) c cs
      where
        afterSpace = prev == ' ' || prev == '\t'
        toEnd = ([(p, lineEnd, GComment)], False)
        quoted k = let end = p + k + 2 in prepend (p, end, GString) (scan end False c (drop (k + 1) cs))
    openBlock p rest = case breakOn rest of
      Just k -> prepend (p, p + k + 4, GComment) (scan (p + k + 4) False '/' (drop (k + 2) rest))
      Nothing -> ([(p, lineEnd, GComment)], True)
    closeBlock p rest = case breakOn rest of
      Just k -> prepend (p, p + k + 2, GComment) (scan (p + k + 2) False '/' (drop (k + 2) rest))
      Nothing -> ([(p, lineEnd, GComment) | not (null rest)], True)
    prepend t (ts, b) = (t : ts, b)

next :: String -> String -> Bool
next _ [] = True
next cs (c : _) = c `elem` cs

breakOn :: String -> Maybe Int
breakOn = find 0
  where
    find _ [] = Nothing
    find k s@(_ : cs)
      | "*/" `isPrefixOf` s = Just k
      | otherwise = find (k + 1) cs

closing :: Char -> String -> Maybe Int
closing q = find 0
  where
    find _ [] = Nothing
    find k (c : cs)
      | q == '"' && c == '\\' = case cs of
          [] -> Nothing
          _ : rest -> find (k + 2) rest
      | c == q && (q == '"' || not (startsAlphaNum cs)) = Just k
      | otherwise = find (k + 1) cs
    startsAlphaNum (c : _) = isAlphaNum c
    startsAlphaNum [] = False
