module Samples (run) where

import Control.Exception (evaluate)
import Control.Monad (forM_)
import qualified Data.Map as M
import Data.Text (Text)
import qualified Data.Text as T
import GHC.Stats (gc, gcdetails_live_bytes, getRTSStats)
import SampleText (samples)
import Skylighting.Tokenizer (TokenizerConfig (..), tokenize)
import Skylighting.Types (SourceLine, Syntax, SyntaxMap (..), TokenType (..))
import System.CPUTime (getCPUTime)
import System.Mem (performMajorGC)

run :: M.Map Text Syntax -> IO ()
run syntaxes = do
  live0 <- liveBytes
  forM_ samples $ \(name, code) -> do
    start <- getCPUTime
    result <- evaluate (highlight name code)
    n <- evaluate (size result)
    end <- getCPUTime
    putStrLn $ "FIRST " <> T.unpack name <> " chars=" <> show n <> " ms=" <> show (ms start end)
    case result of
      Left e -> putStrLn ("ERROR " <> e)
      Right ls -> forM_ (concat ls) $ \(tt, t) -> case tt of
        NormalTok -> pure ()
        _ -> putStrLn (show tt <> " " <> show t)
  live1 <- liveBytes
  putStrLn $ "LIVE before=" <> show live0 <> " after=" <> show live1
  let corpus = concat (replicate 200 samples)
  start <- getCPUTime
  total <- evaluate (sum [size (highlight name code) | (name, code) <- corpus])
  end <- getCPUTime
  putStrLn $ "TIME " <> show (length corpus) <> " blocks, " <> show total <> " chars, " <> show (ms start end / fromIntegral (length corpus)) <> " ms per block"
  where
    config = TokenizerConfig {syntaxMap = SyntaxMap syntaxes M.empty M.empty M.empty, traceOutput = False}
    highlight name code = case M.lookup name syntaxes of
      Nothing -> Left ("no syntax " <> T.unpack name)
      Just s -> tokenize config s code
    size :: Either String [SourceLine] -> Int
    size = either (const (-1)) (sum . map (sum . map (T.length . snd)))
    ms :: Integer -> Integer -> Double
    ms start end = fromIntegral (end - start) / 1e9
    liveBytes = do
      performMajorGC
      gcdetails_live_bytes . gc <$> getRTSStats
