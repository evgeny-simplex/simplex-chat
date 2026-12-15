{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}

module Simplex.Chat.ViewStateSpike where

import Control.Exception (evaluate)
import Control.Monad (ap, liftM, replicateM, zipWithM_)
import Data.Bits (shiftL, (.|.))
import Data.ByteString (ByteString)
import qualified Data.ByteString as B
import qualified Data.ByteString.Builder as BB
import Data.ByteString.Builder.Prim ((>$<), (>*<))
import qualified Data.ByteString.Builder.Prim as BP
import qualified Data.ByteString.Lazy as BL
import qualified Data.ByteString.Unsafe as BU
import Data.Char (intToDigit)
import Data.Foldable (toList)
import Data.IORef
import Data.Int (Int64)
import Data.List (intersperse)
import Data.Sequence (Seq, (><), (|>))
import qualified Data.Sequence as S
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import Data.Word (Word8)
import Foreign.C.Types (CInt (..))
import Foreign.Marshal.Alloc (mallocBytes)
import Foreign.Marshal.Utils (copyBytes)
import Foreign.Ptr (Ptr, castPtr)
import Foreign.StablePtr
import Foreign.Storable (poke, pokeElemOff)
import GHC.Stats
import System.Mem (getAllocationCounter, performMajorGC)

data Item = Item
  { itemId :: Int,
    sender :: Text,
    itemTs :: Int,
    status :: Int,
    content :: Text,
    reactions :: [Reaction],
    quote :: Maybe Quote
  }

data Reaction = Reaction Text Int
  deriving (Eq)

data Quote = Quote Int Text
  deriving (Eq)

data Row = Row
  { rowId :: Int,
    rowSender :: Text,
    rowTime :: Text,
    rowStatus :: Int,
    rowText :: Text,
    rowReactions :: [Reaction],
    rowQuote :: Maybe Quote
  }

data Field
  = FSender Text
  | FTime Text
  | FStatus Int
  | FText Text
  | FReactions [Reaction]
  | FQuote (Maybe Quote)

data DiffOp
  = Insert Int Row
  | Update Int Int [Field]
  | Remove Int Int

data Op
  = Open (Seq Item)
  | New Item
  | SetStatus Int Int
  | React Int Text
  | Edit Int Text
  | ScrollUp (Seq Item)
  | ScrollDown (Seq Item)

data Window = Window
  { held :: Seq Item,
    shown :: [Row],
    diff :: [DiffOp],
    applyAlloc :: Int64,
    emitAlloc :: Int64
  }

heldCount :: Int
heldCount = 200

visibleCount :: Int
visibleCount = 60

step :: Op -> Window -> Window
step op Window {held, shown} =
  let held' = applyOp op held
      rows = map render (visible held')
      before = case op of
        Open _ -> []
        _ -> shown
   in Window held' rows (diffRows before rows) 0 0

applyOp :: Op -> Seq Item -> Seq Item
applyOp op items = case op of
  Open new -> new
  New i -> lastHeld (items |> i)
  SetStatus i s -> update i (\it -> it {status = s})
  React i e -> update i (\it -> it {reactions = addReaction e (reactions it)})
  Edit i t -> update i (\it -> it {content = t})
  ScrollUp older -> S.take heldCount (older >< items)
  ScrollDown newer -> lastHeld (items >< newer)
  where
    update i f = maybe items (\ix -> S.adjust' f ix items) (S.findIndexL ((i ==) . itemId) items)

lastHeld :: Seq a -> Seq a
lastHeld s = S.drop (S.length s - heldCount) s

addReaction :: Text -> [Reaction] -> [Reaction]
addReaction e rs
  | any (\(Reaction e' _) -> e' == e) rs = map (\r@(Reaction e' n) -> if e' == e then Reaction e (n + 1) else r) rs
  | otherwise = rs ++ [Reaction e 1]

visible :: Seq Item -> [Item]
visible items = toList (S.drop (S.length items - visibleCount) items)

render :: Item -> Row
render Item {itemId, sender, itemTs, status, content, reactions, quote} =
  Row itemId sender (clock itemTs) status content reactions quote

clock :: Int -> Text
clock ts = T.pack [intToDigit (h `div` 10), intToDigit (h `mod` 10), ':', intToDigit (m `div` 10), intToDigit (m `mod` 10)]
  where
    s = ts `mod` 86400
    h = s `div` 3600
    m = (s `mod` 3600) `div` 60

diffRows :: [Row] -> [Row] -> [DiffOp]
diffRows = go 0
  where
    go k (o : os) (n : ns)
      | rowId o < rowId n = Remove k (rowId o) : go k os (n : ns)
      | rowId n < rowId o = Insert k n : go (k + 1) (o : os) ns
      | otherwise = case changes o n of
          [] -> go (k + 1) os ns
          fs -> Update k (rowId n) fs : go (k + 1) os ns
    go k (o : os) [] = Remove k (rowId o) : go k os []
    go k [] (n : ns) = Insert k n : go (k + 1) [] ns
    go _ [] [] = []

changes :: Row -> Row -> [Field]
changes o n =
  concat
    [ [FSender (rowSender n) | rowSender o /= rowSender n],
      [FTime (rowTime n) | rowTime o /= rowTime n],
      [FStatus (rowStatus n) | rowStatus o /= rowStatus n],
      [FText (rowText n) | rowText o /= rowText n],
      [FReactions (rowReactions n) | rowReactions o /= rowReactions n],
      [FQuote (rowQuote n) | rowQuote o /= rowQuote n]
    ]

encodeDiff :: [DiffOp] -> BB.Builder
encodeDiff = list . map encodeOp

encodeOp :: DiffOp -> BB.Builder
encodeOp = \case
  Insert k Row {rowId, rowSender, rowTime, rowStatus, rowText, rowReactions, rowQuote} ->
    list [int 1, int k, int rowId, str rowSender, str rowTime, int rowStatus, str rowText, encodeReactions rowReactions, encodeQuote rowQuote]
  Update k i fs -> list (int 2 : int k : int i : concatMap encodeField fs)
  Remove k i -> list [int 3, int k, int i]

encodeField :: Field -> [BB.Builder]
encodeField = \case
  FSender s -> [int 1, str s]
  FTime t -> [int 2, str t]
  FStatus s -> [int 3, int s]
  FText t -> [int 4, str t]
  FReactions rs -> [int 5, encodeReactions rs]
  FQuote q -> [int 6, encodeQuote q]

encodeReactions :: [Reaction] -> BB.Builder
encodeReactions = list . map (\(Reaction e n) -> pair (str e) (int n))

encodeQuote :: Maybe Quote -> BB.Builder
encodeQuote = maybe "NIL" (\(Quote q t) -> pair (int q) (str t))

list :: [BB.Builder] -> BB.Builder
list [] = "NIL"
list xs = BB.char7 '(' <> mconcat (intersperse (BB.char7 ' ') xs) <> BB.char7 ')'

pair :: BB.Builder -> BB.Builder -> BB.Builder
pair a b = BB.char7 '(' <> a <> " . " <> b <> BB.char7 ')'

int :: Int -> BB.Builder
int = BB.intDec

str :: Text -> BB.Builder
str s
  | T.null s = "NIL"
  | otherwise = BB.char7 '"' <> TE.encodeUtf8BuilderEscaped escapePrim s <> BB.char7 '"'

escapePrim :: BP.BoundedPrim Word8
escapePrim =
  BP.condB (== 127) (BP.liftFixedToBounded (const (94, 63) >$< BP.word8 >*< BP.word8)) $
    BP.condB (< 32) (BP.liftFixedToBounded ((\c -> (94, c .|. 64)) >$< BP.word8 >*< BP.word8)) $
      BP.condB (\c -> c == 34 || c == 92 || c == 94) (BP.liftFixedToBounded ((\c -> (92, c)) >$< BP.word8 >*< BP.word8)) $
        BP.liftFixedToBounded BP.word8

newtype Get a = Get {runGet :: ByteString -> Maybe (a, ByteString)}

instance Functor Get where
  fmap = liftM

instance Applicative Get where
  pure a = Get $ \s -> Just (a, s)
  (<*>) = ap

instance Monad Get where
  Get g >>= f = Get $ \s -> g s >>= \(a, rest) -> runGet (f a) rest

wordG :: Get Int
wordG = Get $ \s ->
  if B.length s < 4
    then Nothing
    else Just (foldr (\k acc -> acc `shiftL` 8 .|. fromIntegral (BU.unsafeIndex s k)) 0 [0 .. 3], B.drop 4 s)

textG :: Get Text
textG =
  wordG >>= \n -> Get $ \s ->
    if B.length s < n
      then Nothing
      else either (const Nothing) (\t -> Just (t, B.drop n s)) (TE.decodeUtf8' (B.take n s))

itemG :: Get Item
itemG = Item <$> wordG <*> textG <*> wordG <*> wordG <*> textG <*> reactionsG <*> quoteG
  where
    reactionsG = wordG >>= \n -> replicateM n (Reaction <$> textG <*> wordG)
    quoteG = wordG >>= \q -> if q == 0 then pure Nothing else Just . Quote q <$> textG

itemsG :: Get (Seq Item)
itemsG = wordG >>= \n -> S.replicateA n itemG

opG :: Get Op
opG =
  wordG >>= \case
    0 -> Open <$> itemsG
    1 -> New <$> itemG
    2 -> SetStatus <$> wordG <*> wordG
    3 -> React <$> wordG <*> textG
    4 -> Edit <$> wordG <*> textG
    5 -> ScrollUp <$> itemsG
    6 -> ScrollDown <$> itemsG
    _ -> Get (const Nothing)

foreign export ccall "chat_vs_new" vsNew :: IO (StablePtr (IORef Window))

foreign export ccall "chat_vs_apply" vsApply :: StablePtr (IORef Window) -> Ptr Word8 -> CInt -> IO CInt

foreign export ccall "chat_vs_emit" vsEmit :: StablePtr (IORef Window) -> Ptr CInt -> IO (Ptr Word8)

foreign export ccall "chat_vs_nop" vsNop :: StablePtr (IORef Window) -> IO CInt

foreign export ccall "chat_vs_stats" vsStats :: StablePtr (IORef Window) -> Ptr Int64 -> IO CInt

foreign export ccall "chat_vs_gc" vsGc :: IO ()

vsNew :: IO (StablePtr (IORef Window))
vsNew = newIORef (Window S.empty [] [] 0 0) >>= newStablePtr

vsApply :: StablePtr (IORef Window) -> Ptr Word8 -> CInt -> IO CInt
vsApply sp p len = do
  ref <- deRefStablePtr sp
  a0 <- getAllocationCounter
  input <- B.packCStringLen (castPtr p, fromIntegral len)
  case runGet opG input of
    Just (op, rest) | B.null rest -> do
      w <- step op <$> readIORef ref
      n <- evaluate (length (diff w))
      a1 <- getAllocationCounter
      writeIORef ref w {applyAlloc = a0 - a1}
      pure (fromIntegral n)
    _ -> pure (-1)

vsEmit :: StablePtr (IORef Window) -> Ptr CInt -> IO (Ptr Word8)
vsEmit sp lenPtr = do
  ref <- deRefStablePtr sp
  a0 <- getAllocationCounter
  w <- readIORef ref
  let s = BL.toStrict (BB.toLazyByteString (encodeDiff (diff w)))
      n = B.length s
  buf <- mallocBytes n
  BU.unsafeUseAsCString s $ \src -> copyBytes buf (castPtr src) n
  poke lenPtr (fromIntegral n)
  a1 <- getAllocationCounter
  writeIORef ref w {emitAlloc = a0 - a1}
  pure buf

vsNop :: StablePtr (IORef Window) -> IO CInt
vsNop _ = pure 0

vsStats :: StablePtr (IORef Window) -> Ptr Int64 -> IO CInt
vsStats sp p = do
  Window {applyAlloc, emitAlloc} <- readIORef =<< deRefStablePtr sp
  enabled <- getRTSStatsEnabled
  rts <- if enabled then rtsValues <$> getRTSStats else pure []
  let vals = applyAlloc : emitAlloc : rts
  zipWithM_ (pokeElemOff p) [0 ..] vals
  pure (fromIntegral (length vals))
  where
    rtsValues s =
      [ fromIntegral (gcs s),
        fromIntegral (major_gcs s),
        fromIntegral (allocated_bytes s),
        fromIntegral (max_live_bytes s),
        fromIntegral (max_mem_in_use_bytes s),
        gc_elapsed_ns s,
        gc_cpu_ns s,
        nonmoving_gc_sync_elapsed_ns s,
        nonmoving_gc_sync_max_elapsed_ns s,
        nonmoving_gc_elapsed_ns s,
        nonmoving_gc_max_elapsed_ns s,
        fromIntegral (gcdetails_live_bytes (gc s)),
        fromIntegral (gcdetails_mem_in_use_bytes (gc s)),
        gcdetails_elapsed_ns (gc s),
        fromIntegral (gcdetails_gen (gc s))
      ]

vsGc :: IO ()
vsGc = performMajorGC
