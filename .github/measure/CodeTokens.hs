{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

module CodeTokens (CodeToken (..), Language (..), language, codeTokens) where

import Data.Char (isAlpha, isAlphaNum, isDigit, isHexDigit, isSpace, isUpper)
import Data.List (find)
import qualified Data.Set as S
import Data.Text (Text)
import qualified Data.Text as T

data CodeToken = Comment | Keyword | TypeName | StringLiteral | NumberLiteral | AddedLine | RemovedLine | HunkHeader
  deriving (Eq, Show)

data Language = Shell | Haskell | JSON | TypeScript | Diff | Swift | Kotlin | YAML
  deriving (Eq, Show)

language :: Text -> Maybe Language
language t = case T.toLower t of
  "sh" -> Just Shell
  "bash" -> Just Shell
  "shell" -> Just Shell
  "zsh" -> Just Shell
  "console" -> Just Shell
  "haskell" -> Just Haskell
  "hs" -> Just Haskell
  "json" -> Just JSON
  "ts" -> Just TypeScript
  "typescript" -> Just TypeScript
  "tsx" -> Just TypeScript
  "js" -> Just TypeScript
  "javascript" -> Just TypeScript
  "jsx" -> Just TypeScript
  "diff" -> Just Diff
  "patch" -> Just Diff
  "swift" -> Just Swift
  "kotlin" -> Just Kotlin
  "kt" -> Just Kotlin
  "yaml" -> Just YAML
  "yml" -> Just YAML
  _ -> Nothing

data Syntax = Syntax
  { lineComments :: [Text],
    blockComment :: Maybe (Text, Text, Bool),
    quotes :: [Char],
    tripleQuotes :: Bool,
    primeInNames :: Bool,
    keywords :: S.Set Text,
    capitalTypes :: Bool
  }

syntax :: Language -> Syntax
syntax = \case
  Shell -> Syntax ["#"] Nothing "\"'" False False (ws "if then else elif fi for while until do done case esac in function return local export readonly set unset shift exit break continue select time") False
  Haskell -> Syntax ["--"] (Just ("{-", "-}", True)) "\"'" False True (ws "module import qualified as hiding where let in do case of if then else data type newtype class instance deriving forall infixl infixr infix foreign pattern mdo rec proc") True
  JSON -> Syntax [] Nothing "\"" False False (ws "true false null") False
  TypeScript -> Syntax ["//"] (Just ("/*", "*/", False)) "\"'`" False False (ws "abstract as async await break case catch class const continue debugger declare default delete do else enum export extends false finally for from function get if implements import in instanceof interface keyof let namespace new null of private protected public readonly return set static super switch this throw true try type typeof undefined var void while yield") True
  Diff -> Syntax [] Nothing "" False False S.empty False
  Swift -> Syntax ["//"] (Just ("/*", "*/", True)) "\"" True False (ws "actor any as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough false fileprivate final for func guard if import in init inout internal is let mutating nil nonisolated open operator override private protocol public repeat rethrows return self Self some static struct subscript super switch throw throws true try typealias var weak where while") True
  Kotlin -> Syntax ["//"] (Just ("/*", "*/", True)) "\"'" True False (ws "abstract annotation as break by catch class companion const constructor continue data do else enum false final finally for fun if import in inline interface internal is lateinit null object open operator out override package private protected public reified return sealed super suspend this throw true try typealias val var vararg when where while") True
  YAML -> Syntax ["#"] Nothing "\"'" False False (ws "true false null yes no on off") False
  where
    ws = S.fromList . T.words

codeTokens :: Language -> Text -> [(Int, Int, CodeToken)]
codeTokens Diff = diffTokens
codeTokens lang = go 0 ' '
  where
    s = syntax lang
    go :: Int -> Char -> Text -> [(Int, Int, CodeToken)]
    go i prev t = case T.uncons t of
      Nothing -> []
      Just (c, rest)
        | Just _ <- find (`T.isPrefixOf` t) (lineComments s), commentStart prev ->
            let (cm, t') = T.break (== '\n') t
             in token i cm Comment t'
        | Just (open, close, nests) <- blockComment s, open `T.isPrefixOf` t ->
            let n = blockLength open close nests t
                (cm, t') = T.splitAt n t
             in token i cm Comment t'
        | tripleQuotes s, "\"\"\"" `T.isPrefixOf` t ->
            let (body, t') = T.breakOn "\"\"\"" (T.drop 3 t)
                str = T.concat ["\"\"\"", body, T.take 3 t']
             in token i str StringLiteral (T.drop 3 t')
        | c `elem` quotes s && not (c == '\'' && primeInNames s && isNameChar prev) ->
            let n = stringLength c rest
                (str, t') = T.splitAt (n + 1) t
             in token i str StringLiteral t'
        | isDigit c && not (isNameChar prev) ->
            let (num, t') = T.span isNumberChar t
             in token i num NumberLiteral t'
        | isAlpha c || c == '_' ->
            let (word, t') = T.span (\x -> isNameChar x || (primeInNames s && x == '\'')) t
                n = T.length word
                next = go (i + n) (T.last word) t'
             in if S.member word (keywords s)
                  then (i, i + n, Keyword) : next
                  else if capitalTypes s && isUpper c then (i, i + n, TypeName) : next else next
        | otherwise -> go (i + 1) c rest
      where
        token start txt cls t' =
          let n = T.length txt
           in (start, start + n, cls) : go (start + n) (if T.null txt then prev else T.last txt) t'
    commentStart prev = lang /= Shell || isSpace prev || prev == ';'

blockLength :: Text -> Text -> Bool -> Text -> Int
blockLength open close nests = go 0 (0 :: Int)
  where
    go n depth t
      | T.null t = n
      | close `T.isPrefixOf` t = if depth <= 1 then n + T.length close else go (n + T.length close) (depth - 1) (T.drop (T.length close) t)
      | open `T.isPrefixOf` t = go (n + T.length open) (if nests || depth == 0 then depth + 1 else depth) (T.drop (T.length open) t)
      | otherwise = go (n + 1) depth (T.drop 1 t)

stringLength :: Char -> Text -> Int
stringLength q = go 1
  where
    go n t = case T.uncons t of
      Nothing -> n - 1
      Just ('\\', t') -> go (n + 2) (T.drop 1 t')
      Just ('\n', _) -> n - 1
      Just (x, t')
        | x == q -> n
        | otherwise -> go (n + 1) t'

diffTokens :: Text -> [(Int, Int, CodeToken)]
diffTokens = go 0 . T.splitOn "\n"
  where
    go _ [] = []
    go i (l : ls) =
      let n = T.length l
          rest = go (i + n + 1) ls
       in case T.uncons l of
            Just ('+', _) | not ("+++" `T.isPrefixOf` l) -> (i, i + n, AddedLine) : rest
            Just ('-', _) | not ("---" `T.isPrefixOf` l) -> (i, i + n, RemovedLine) : rest
            Just ('@', _) | "@@" `T.isPrefixOf` l -> (i, i + n, HunkHeader) : rest
            _ -> rest

isNameChar :: Char -> Bool
isNameChar x = isAlphaNum x || x == '_'

isNumberChar :: Char -> Bool
isNumberChar x = isHexDigit x || x == '.' || x == '_' || x == 'x' || x == 'X'
