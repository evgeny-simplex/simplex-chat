{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE StrictData #-}

module SimplexGen () where

import Control.Concurrent (forkOS, threadDelay)
import Control.Exception (SomeException, displayException, try)
import Control.Monad (forM, forM_, unless, void, when)
import Data.Array (Array, listArray, (!))
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import Data.Bits (shiftL, shiftR, xor, (.|.))
import Data.IORef
import qualified Data.IntMap.Strict as IM
import Data.List (sort)
import qualified Data.Map.Strict as M
import Data.Text (Text)
import qualified Data.Text.Foreign as TF
import Data.Word
import Foreign.C.String (CString, withCString)
import Foreign.C.Types (CInt (..))
import Foreign.Marshal.Alloc (malloc)
import Foreign.Ptr
import Foreign.StablePtr
import Foreign.Storable
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Stats
import System.Mem (getAllocationCounter)
import Text.Printf (printf)

type Log = CString -> IO ()

data Chat = Chat
  { chatIndex :: Int,
    chatKey :: Word64,
    unread :: Int,
    minutes :: Int,
    isGroup :: Bool,
    message :: Int,
    alive :: Bool,
    sent :: Bool,
    chatName :: Text
  }

data Model = Model
  { chats :: IM.IntMap Chat,
    chatCount :: Int,
    order :: M.Map Word64 Int,
    sentCount :: Int,
    clock :: Int,
    stamp :: Word64,
    rng :: Word32,
    burst :: Int,
    churn :: Int,
    ticks :: Int,
    running :: Bool
  }

data Timing = Timing
  { timingName :: String,
    count :: IORef Int,
    writeNs :: IOUArray Int Word64,
    changeNs :: IOUArray Int Word64,
    endNs :: IOUArray Int Word64,
    allocated :: IOUArray Int Word64,
    collections :: IORef Int,
    collectionNs :: IOUArray Int Word64,
    migrated :: IORef Int,
    cpus :: IORef Word32
  }

data Gen = Gen
  { stream :: Word32,
    logFn :: FunPtr Log,
    model :: IORef Model,
    offCell :: Ptr Word32,
    statsOn :: Bool,
    tOpen :: Timing,
    tRange :: Timing,
    tBurst :: Timing,
    tChurn :: Timing,
    tEvent :: Timing
  }

data Run = Run Word32 Word32 Word16 Word16

foreign import ccall unsafe "simplex_stream_begin" streamBegin :: Word32 -> IO CInt

foreign import ccall unsafe "simplex_stream_end" streamEnd :: Word32 -> IO ()

foreign import ccall unsafe "simplex_stream_node_new" streamNodeNew :: Word32 -> Word32 -> Word16 -> Word32 -> Word64 -> Word16 -> IO CInt

foreign import ccall unsafe "simplex_stream_node_move" streamNodeMove :: Word32 -> Word32 -> Word32 -> Word64 -> Word16 -> IO CInt

foreign import ccall unsafe "simplex_stream_node_drop" streamNodeDrop :: Word32 -> Word32 -> Word16 -> IO CInt

foreign import ccall unsafe "simplex_stream_reserve" streamReserve :: Word32 -> Word32 -> Word16 -> Word16 -> Word16 -> IO (Ptr ())

foreign import ccall unsafe "simplex_stream_pool_reserve" streamPoolReserve :: Word32 -> Word32 -> Word32 -> Ptr Word32 -> IO (Ptr Word8)

foreign import ccall unsafe "simplex_stream_take_events" streamTakeEvents :: Word32 -> IO (Ptr ())

foreign import ccall unsafe "simplex_stream_return" streamReturn :: Ptr () -> IO ()

foreign import ccall unsafe "sched_getcpu" schedGetCpu :: IO CInt

foreign import ccall unsafe "simplex_gen_pin_little" pinLittle :: IO CInt

foreign import ccall "dynamic" callLog :: FunPtr Log -> Log

foreign export ccall "simplex_gen_hs_new" genNew :: Word32 -> FunPtr Log -> IO (StablePtr Gen)

foreign export ccall "simplex_gen_hs_open" genOpen :: StablePtr Gen -> IO ()

foreign export ccall "simplex_gen_hs_tick" genTick :: StablePtr Gen -> IO ()

foreign export ccall "simplex_gen_hs_start" genStart :: Word32 -> FunPtr Log -> IO (StablePtr Gen)

foreign export ccall "simplex_gen_hs_stop" genStop :: StablePtr Gen -> IO ()

root :: Word32
root = 1

openChats, capacity, firstRange, samples :: Int
openChats = 785
capacity = 1200
firstRange = 40
samples = 4096

keyBase :: Word64
keyBase = 1 `shiftL` 40

nRow, nAvatar, nContent, nTop, nName, nTime, nBottom, nPreview, nBadge, nBadgeText :: Word32
nRow = 0
nAvatar = 1
nContent = 2
nTop = 3
nName = 4
nTime = 5
nBottom = 6
nPreview = 7
nBadge = 8
nBadgeText = 9

opStyle, opPaint, opText, opA11y, opInput, opList :: Word16
opStyle = 4
opPaint = 5
opText = 6
opA11y = 7
opInput = 8
opList = 11

evTap, evAction, evRange, evCommand :: Word16
evTap = 64
evAction = 65
evRange = 66
evCommand = 67

kindBox, kindText, animNone, animDefault :: Word16
kindBox = 0
kindText = 1
animNone = 0
animDefault = 1

sDirection, sJustify, sAlignItems, sGrow, sShrink, sWidth, sHeight, sMinWidth, sMargin, sPadding, sTextRole, sMaxLines :: Word16
sDirection = 0
sJustify = 1
sAlignItems = 2
sGrow = 4
sShrink = 5
sWidth = 6
sHeight = 7
sMinWidth = 8
sMargin = 10
sPadding = 11
sTextRole = 13
sMaxLines = 14

uPoints, uEnum, eTop, eStart, eHorizontal, eVertical, eAll :: Word8
uPoints = 0
uEnum = 3
eTop = 0
eStart = 2
eHorizontal = 4
eVertical = 5
eAll = 6

dirColumn, dirRow, alignStart, alignCenter, justifyCenter, textTitle, textBody, textCaption, textBadge :: Int
dirColumn = 0
dirRow = 1
alignStart = 2
alignCenter = 3
justifyCenter = 1
textTitle = 0
textBody = 1
textCaption = 2
textBadge = 3

paintAccent, paintAvatar, runBold, runItalic, a11yAll :: Word16
paintAccent = 2
paintAvatar = 10
runBold = 1
runItalic = 2
a11yAll = 7

cmdBurst, cmdChurn, cmdStop, cmdReport, actionOpen, actionMenu, a11yPin, a11yRead, a11yDelete :: Word32
cmdBurst = 1
cmdChurn = 2
cmdStop = 3
cmdReport = 4
actionOpen = 1
actionMenu = 2
a11yPin = 1
a11yRead = 2
a11yDelete = 4

table :: [Text] -> Array Int Text
table xs = listArray (0, length xs - 1) xs

firsts, lasts, groups, messages, days :: Array Int Text
firsts = table ["Alice", "Bob", "Carol", "Dmitri", "Eve", "Farida", "Gustavo", "Hana", "Ivan", "Jun", "Kofi", "Lena", "Mateo", "Nadia", "Oskar", "Priya", "Quentin", "Rosa", "Sven", "Tomoko", "Uma", "Viktor", "Wen", "Ximena", "Yusuf", "Zoe", "Ольга", "José", "Søren", "Zoë"]
lasts = table ["Adams", "Brown", "Chen", "Dubois", "Evans", "Fischer", "García", "Hughes", "Ivanova", "Jensen", "Kim", "Lopez", "Müller", "Nakamura", "Okafor", "Petrov"]
groups = table ["Hiking 🏔", "Family", "Book club", "Work: platform team", "Neighbours", "SimpleX users", "Футбол по средам", "Climbing"]
messages =
  table
    [ "See you tomorrow!",
      "Can you send me the photos from Saturday? I'd love to print a few of them.",
      "ok",
      "The meeting moved to 3pm, the room is the same as last week.",
      "Have you tried the new version? Delivery receipts are much faster now and the battery use is lower.",
      "😂😂😂",
      "I'll be there in 10 minutes",
      "Thanks a lot, that was really helpful. Let me know if I can return the favour some time soon.",
      "Привет! Как дела?",
      "Did anyone find my keys? I think I left them at the café near the station.",
      "Voice message (0:42)",
      "Let's meet at the usual place at 7",
      "Here is the link to the document we discussed, please review the second section before Friday.",
      "Happy birthday! 🎉",
      "No worries",
      "The train is delayed again, I'll be about 20 minutes late, sorry everyone."
    ]
days = table ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

newChat :: Int -> Word64 -> Int -> Int -> Chat
newChat c k m u =
  Chat
    { chatIndex = c,
      chatKey = k,
      unread = u,
      minutes = m,
      isGroup = c `rem` 3 == 0,
      message = c,
      alive = True,
      sent = False,
      chatName = if c `rem` 3 == 0 then groups ! (c `rem` 8) else firsts ! (c `rem` 30) <> " " <> lasts ! ((c `quot` 30) `rem` 16)
    }

base :: Chat -> Word32
base ch = 16 + fromIntegral (chatIndex ch) * 16

nextRandom :: Word32 -> Word32
nextRandom x0 = x3
  where
    x1 = x0 `xor` (x0 `shiftL` 13)
    x2 = x1 `xor` (x1 `shiftR` 17)
    x3 = x2 `xor` (x2 `shiftL` 5)

orderAt :: Model -> Int -> Int
orderAt m i = snd (M.elemAt i (order m))

say :: Gen -> String -> IO ()
say g s = withCString s (callLog (logFn g))

newTiming :: String -> IO Timing
newTiming name = do
  count <- newIORef 0
  writeNs <- newArray (0, samples - 1) 0
  changeNs <- newArray (0, samples - 1) 0
  endNs <- newArray (0, samples - 1) 0
  allocated <- newArray (0, samples - 1) 0
  collections <- newIORef 0
  collectionNs <- newArray (0, samples - 1) 0
  migrated <- newIORef 0
  cpus <- newIORef 0
  pure Timing {timingName = name, count, writeNs, changeNs, endNs, allocated, collections, collectionNs, migrated, cpus}

newGen :: Word32 -> FunPtr Log -> IO Gen
newGen stream logFn = do
  model <- newIORef Model {chats = IM.empty, chatCount = 0, order = M.empty, sentCount = 0, clock = 0, stamp = 0, rng = 12345, burst = 0, churn = 0, ticks = 0, running = True}
  offCell <- malloc
  statsOn <- getRTSStatsEnabled
  tOpen <- newTiming "open"
  tRange <- newTiming "range"
  tBurst <- newTiming "burst"
  tChurn <- newTiming "churn"
  tEvent <- newTiming "event"
  pure Gen {stream, logFn, model, offCell, statsOn, tOpen, tRange, tBurst, tChurn, tEvent}

gcCount :: Gen -> IO Word32
gcCount g = if statsOn g then gcs <$> getRTSStats else pure 0

cpuBit :: CInt -> Word32
cpuBit c = if c >= 0 && c < 32 then 1 `shiftL` fromIntegral c else 0

change :: Gen -> Timing -> (Model -> Maybe (Model, IO ())) -> IO ()
change g t update = do
  gcs0 <- gcCount g
  a0 <- getAllocationCounter
  t0 <- getMonotonicTimeNSec
  m <- readIORef (model g)
  forM_ (update m) $ \(m', writes) -> do
    writeIORef (model g) $! m'
    cpu0 <- schedGetCpu
    w0 <- getMonotonicTimeNSec
    _ <- streamBegin (stream g)
    writes
    e0 <- getMonotonicTimeNSec
    streamEnd (stream g)
    t1 <- getMonotonicTimeNSec
    a1 <- getAllocationCounter
    cpu1 <- schedGetCpu
    n <- readIORef (count t)
    when (n < samples) $ do
      writeArray (writeNs t) n (t1 - w0)
      writeArray (changeNs t) n (t1 - t0)
      writeArray (endNs t) n (t1 - e0)
      writeArray (allocated t) n (fromIntegral (a0 - a1))
    writeIORef (count t) (n + 1)
    when (cpu1 /= cpu0) $ modifyIORef' (migrated t) (+ 1)
    modifyIORef' (cpus t) (.|. (cpuBit cpu0 .|. cpuBit cpu1))
    when (statsOn g) $ do
      s <- getRTSStats
      when (gcs s /= gcs0) $ do
        k <- readIORef (collections t)
        when (k < samples) $ writeArray (collectionNs t) k (fromIntegral (gcdetails_elapsed_ns (gc s)))
        writeIORef (collections t) (k + 1)

record :: Gen -> Word32 -> Word16 -> Word16 -> Word16 -> (Ptr () -> IO ()) -> IO ()
record g node op prop size fill = do
  r <- streamReserve (stream g) node op prop size
  unless (r == nullPtr) (fill r)
{-# INLINE record #-}

style :: Gen -> Word32 -> Word16 -> Word8 -> Word8 -> Float -> IO ()
style g node prop edge unit value =
  record g node opStyle (prop .|. fromIntegral edge `shiftL` 8) 16 $ \r -> do
    pokeByteOff r 8 prop
    pokeByteOff r 10 edge
    pokeByteOff r 11 unit
    pokeByteOff r 12 value

enumStyle :: Gen -> Word32 -> Word16 -> Int -> IO ()
enumStyle g node prop value = style g node prop eAll uEnum (fromIntegral value)

points :: Gen -> Word32 -> Word16 -> Word8 -> Float -> IO ()
points g node prop edge = style g node prop edge uPoints

paint :: Gen -> Word32 -> Word16 -> Word16 -> Float -> Float -> IO ()
paint g node background tint radius opacity =
  record g node opPaint 0 24 $ \r -> do
    pokeByteOff r 8 background
    pokeByteOff r 10 tint
    pokeByteOff r 12 radius
    pokeByteOff r 16 opacity

input :: Gen -> Word32 -> Word32 -> Word32 -> IO ()
input g node tap longPress =
  record g node opInput 0 16 $ \r -> do
    pokeByteOff r 8 tap
    pokeByteOff r 12 longPress

list :: Gen -> Word32 -> Word32 -> Word32 -> Word32 -> IO ()
list g node n from to =
  record g node opList 0 24 $ \r -> do
    pokeByteOff r 8 n
    pokeByteOff r 12 from
    pokeByteOff r 16 to

nodeNew :: Gen -> Word32 -> Word16 -> Word32 -> Word64 -> Word16 -> IO ()
nodeNew g node kind parent key animation = void $ streamNodeNew (stream g) node kind parent key animation

nodeMove :: Gen -> Word32 -> Word32 -> Word64 -> Word16 -> IO ()
nodeMove g node parent key animation = void $ streamNodeMove (stream g) node parent key animation

nodeDrop :: Gen -> Word32 -> Word16 -> IO ()
nodeDrop g node animation = void $ streamNodeDrop (stream g) node animation

poolReserve :: Gen -> Int -> Word32 -> (Ptr Word8 -> Word32 -> IO ()) -> IO ()
poolReserve g len align fill = do
  p <- streamPoolReserve (stream g) (fromIntegral len) align (offCell g)
  unless (p == nullPtr) $ peek (offCell g) >>= fill p
{-# INLINE poolReserve #-}

text :: Gen -> Word32 -> Int -> (Ptr Word8 -> IO ()) -> [Run] -> IO ()
text g node len fill runs =
  poolReserve g len 1 $ \dst textOff -> do
    fill dst
    poolReserve g (12 * length runs) 4 $ \runsDst runsOff -> do
      forM_ (zip [0, 12 ..] runs) $ \(i, Run start end runStyle role) -> do
        pokeByteOff runsDst i start
        pokeByteOff runsDst (i + 4) end
        pokeByteOff runsDst (i + 8) runStyle
        pokeByteOff runsDst (i + 10) role
      record g node opText 0 24 $ \r -> do
        pokeByteOff r 8 textOff
        pokeByteOff r 12 (fromIntegral len :: Word32)
        pokeByteOff r 16 (fromIntegral (length runs) :: Word32)
        pokeByteOff r 20 runsOff

a11y :: Gen -> Word32 -> Word16 -> Word16 -> Int -> (Ptr Word8 -> IO ()) -> IO ()
a11y g node role actions len fill =
  poolReserve g len 1 $ \dst labelOff -> do
    fill dst
    record g node opA11y 0 24 $ \r -> do
      pokeByteOff r 8 role
      pokeByteOff r 10 actions
      pokeByteOff r 12 labelOff
      pokeByteOff r 16 (fromIntegral len :: Word32)

copyText :: Ptr Word8 -> Int -> Int -> Text -> IO Int
copyText dst cap pos t = do
  let len = TF.lengthWord8 t
      n = min (cap - pos) len
  when (n > 0) $ TF.unsafeCopyToPtr (TF.takeWord8 (fromIntegral n) t) (dst `plusPtr` pos)
  pure (pos + len)

copyByte :: Ptr Word8 -> Int -> Int -> Word8 -> IO Int
copyByte dst cap pos b = do
  when (pos < cap) $ pokeByteOff dst pos b
  pure (pos + 1)

digits :: Int -> Int
digits v = if v < 10 then 1 else 1 + digits (v `quot` 10)

copyDecimal :: Ptr Word8 -> Int -> Int -> Int -> IO Int
copyDecimal dst cap pos v = go (pos + len - 1) v >> pure (pos + len)
  where
    len = digits v
    go i x = do
      _ <- copyByte dst cap i (fromIntegral (48 + x `rem` 10))
      when (x >= 10) $ go (i - 1) (x `quot` 10)

copyTwoDigits :: Ptr Word8 -> Int -> Int -> Int -> IO Int
copyTwoDigits dst cap pos v = copyByte dst cap pos (fromIntegral (48 + v `quot` 10)) >>= \p -> copyByte dst cap p (fromIntegral (48 + v `rem` 10))

dayName :: Chat -> Text
dayName ch = days ! ((negate (minutes ch) `quot` 1440) `rem` 7)

timeLength :: Chat -> Int
timeLength ch = if minutes ch >= 0 then 5 else TF.lengthWord8 (dayName ch)

copyTime :: Ptr Word8 -> Int -> Int -> Chat -> IO Int
copyTime dst cap pos ch
  | m >= 0 = copyTwoDigits dst cap pos (m `quot` 60 `rem` 24) >>= \p -> copyByte dst cap p 58 >>= \p' -> copyTwoDigits dst cap p' (m `rem` 60)
  | otherwise = copyText dst cap pos (dayName ch)
  where
    m = minutes ch

previewSender :: Chat -> Maybe Text
previewSender ch = if isGroup ch then Just (firsts ! ((message ch * 7 + chatIndex ch) `rem` 30)) else Nothing

previewMessage :: Chat -> Text
previewMessage ch = messages ! ((message ch + chatIndex ch) `rem` 16)

previewLength :: Chat -> Int
previewLength ch = min 255 (maybe 0 ((+ 2) . TF.lengthWord8) (previewSender ch) + TF.lengthWord8 (previewMessage ch))

copyPreview :: Ptr Word8 -> Int -> Int -> Chat -> IO Int
copyPreview dst cap pos ch = do
  let len = previewLength ch
      cap' = min cap (pos + len)
  p <- maybe (pure pos) (\s -> copyText dst cap' pos s >>= \p' -> copyText dst cap' p' ": ") (previewSender ch)
  _ <- copyText dst cap' p (previewMessage ch)
  pure (pos + len)

previewRuns :: Chat -> [Run]
previewRuns ch = case previewSender ch of
  Just s -> Run 0 (bytes s + 1) runBold 1 : italic (bytes s + 2)
  Nothing -> italic 0
  where
    bytes = fromIntegral . TF.lengthWord8
    italic start = [Run start (start + bytes (previewMessage ch)) runItalic 0 | message ch `rem` 4 == 0]

labelLength :: Chat -> Int
labelLength ch = min 511 (TF.lengthWord8 (chatName ch) + 2 + unreadLength + timeLength ch + 2 + previewLength ch)
  where
    unreadLength = if unread ch > 0 then digits (unread ch) + 9 else 0

copyLabel :: Ptr Word8 -> Int -> Chat -> IO ()
copyLabel dst cap ch = do
  p1 <- copyText dst cap 0 (chatName ch) >>= \p -> copyText dst cap p ", "
  p2 <- if unread ch > 0 then copyDecimal dst cap p1 (unread ch) >>= \p -> copyText dst cap p " unread, " else pure p1
  p3 <- copyTime dst cap p2 ch >>= \p -> copyText dst cap p ", "
  void $ copyPreview dst cap p3 ch

writeName :: Gen -> Chat -> IO ()
writeName g ch = text g (base ch + nName) len (\d -> void (copyText d len 0 (chatName ch))) []
  where
    len = TF.lengthWord8 (chatName ch)

writeTime :: Gen -> Chat -> IO ()
writeTime g ch = text g (base ch + nTime) len (\d -> void (copyTime d len 0 ch)) []
  where
    len = timeLength ch

writePreview :: Gen -> Chat -> IO ()
writePreview g ch = text g (base ch + nPreview) len (\d -> void (copyPreview d len 0 ch)) (previewRuns ch)
  where
    len = previewLength ch

writeBadgeText :: Gen -> Chat -> IO ()
writeBadgeText g ch = text g (base ch + nBadgeText) len (\d -> void (copyDecimal d len 0 (unread ch))) []
  where
    len = digits (unread ch)

writeBadge :: Gen -> Chat -> Word16 -> IO ()
writeBadge g ch animation = do
  let b = base ch
  nodeNew g (b + nBadge) kindBox (b + nBottom) 2 animation
  points g (b + nBadge) sMinWidth eAll 22
  points g (b + nBadge) sHeight eAll 22
  points g (b + nBadge) sPadding eHorizontal 6
  points g (b + nBadge) sMargin eStart 8
  points g (b + nBadge) sMargin eTop 2
  enumStyle g (b + nBadge) sDirection dirRow
  enumStyle g (b + nBadge) sJustify justifyCenter
  enumStyle g (b + nBadge) sAlignItems alignCenter
  paint g (b + nBadge) paintAccent 0 11 1
  nodeNew g (b + nBadgeText) kindText (b + nBadge) 1 animNone
  enumStyle g (b + nBadgeText) sTextRole textBadge
  enumStyle g (b + nBadgeText) sMaxLines 1
  writeBadgeText g ch

writeA11y :: Gen -> Chat -> IO ()
writeA11y g ch = a11y g (base ch + nRow) 1 a11yAll len (\d -> copyLabel d len ch)
  where
    len = labelLength ch

writeRow :: Gen -> Chat -> Word16 -> IO ()
writeRow g ch animation = do
  let b = base ch
  nodeNew g (b + nRow) kindBox root (chatKey ch) animation
  enumStyle g (b + nRow) sDirection dirRow
  enumStyle g (b + nRow) sAlignItems alignCenter
  points g (b + nRow) sPadding eHorizontal 16
  points g (b + nRow) sPadding eVertical 10
  input g (b + nRow) actionOpen actionMenu
  nodeNew g (b + nAvatar) kindBox (b + nRow) 1 animNone
  points g (b + nAvatar) sWidth eAll 56
  points g (b + nAvatar) sHeight eAll 56
  paint g (b + nAvatar) (paintAvatar + fromIntegral (chatIndex ch `rem` 8)) 0 28 1
  nodeNew g (b + nContent) kindBox (b + nRow) 2 animNone
  enumStyle g (b + nContent) sDirection dirColumn
  style g (b + nContent) sGrow eAll uPoints 1
  style g (b + nContent) sShrink eAll uPoints 1
  points g (b + nContent) sMinWidth eAll 0
  points g (b + nContent) sMargin eStart 12
  nodeNew g (b + nTop) kindBox (b + nContent) 1 animNone
  enumStyle g (b + nTop) sDirection dirRow
  enumStyle g (b + nTop) sAlignItems alignCenter
  nodeNew g (b + nName) kindText (b + nTop) 1 animNone
  enumStyle g (b + nName) sTextRole textTitle
  enumStyle g (b + nName) sMaxLines 1
  style g (b + nName) sGrow eAll uPoints 1
  style g (b + nName) sShrink eAll uPoints 1
  points g (b + nName) sMinWidth eAll 0
  writeName g ch
  nodeNew g (b + nTime) kindText (b + nTop) 2 animNone
  enumStyle g (b + nTime) sTextRole textCaption
  enumStyle g (b + nTime) sMaxLines 1
  points g (b + nTime) sMargin eStart 8
  writeTime g ch
  nodeNew g (b + nBottom) kindBox (b + nContent) 2 animNone
  enumStyle g (b + nBottom) sDirection dirRow
  enumStyle g (b + nBottom) sAlignItems alignStart
  points g (b + nBottom) sMargin eTop 2
  nodeNew g (b + nPreview) kindText (b + nBottom) 1 animNone
  enumStyle g (b + nPreview) sTextRole textBody
  enumStyle g (b + nPreview) sMaxLines 2
  style g (b + nPreview) sGrow eAll uPoints 1
  style g (b + nPreview) sShrink eAll uPoints 1
  points g (b + nPreview) sMinWidth eAll 0
  writePreview g ch
  when (unread ch > 0) $ writeBadge g ch animNone
  writeA11y g ch

writeList :: Gen -> Model -> IO ()
writeList g m = list g root (fromIntegral (M.size (order m))) 0 (fromIntegral (sentCount m))

openList :: Gen -> IO ()
openList g = do
  change g (tOpen g) $ \m ->
    let unreadAt c = if c `rem` 7 == 0 then c `rem` 13 + 1 else 0
        cs = IM.fromList [(c, newChat c (keyBase + fromIntegral c) (23 * 60 + 59 - c * 3) (unreadAt c)) | c <- [0 .. openChats - 1]]
        firstRows = [0 .. firstRange - 1]
        cs' = foldl' (\acc c -> IM.adjust (\ch -> ch {sent = True}) c acc) cs firstRows
        m' = m {chats = cs', chatCount = openChats, order = M.fromDistinctAscList [(chatKey ch, c) | (c, ch) <- IM.toAscList cs'], sentCount = firstRange, clock = 24 * 60}
        writes = do
          nodeNew g root kindBox 0 0 animNone
          enumStyle g root sDirection dirColumn
          forM_ firstRows $ \c -> writeRow g (cs' IM.! c) animNone
          writeList g m'
     in Just (m', writes)
  report g (tOpen g)

growRange :: Gen -> Int -> IO ()
growRange g to = do
  from <- sentCount <$> readIORef (model g)
  change g (tRange g) $ \m ->
    if to <= sentCount m
      then Nothing
      else
        let end = min to (M.size (order m))
            rows = map (orderAt m) [sentCount m .. end - 1]
            cs = foldl' (\acc c -> IM.adjust (\ch -> ch {sent = True}) c acc) (chats m) rows
            m' = m {chats = cs, sentCount = max (sentCount m) end}
         in Just (m', forM_ rows (\c -> writeRow g (cs IM.! c) animNone) >> writeList g m')
  sentNow <- sentCount <$> readIORef (model g)
  when (to > from) $ say g (printf "hs range %d..%d" from sentNow)

newMessage :: Gen -> Int -> Timing -> IO ()
newMessage g c t = change g t $ \m -> do
  ch <- IM.lookup c (chats m)
  let stamp' = stamp m + 1
      clock' = clock m + 1
      ch' = ch {message = message ch + 1, unread = unread ch + 1, minutes = clock', chatKey = keyBase - stamp', sent = True}
      m' = m {chats = IM.insert c ch' (chats m), order = M.insert (chatKey ch') c (M.delete (chatKey ch) (order m)), stamp = stamp', clock = clock', sentCount = sentCount m + (if sent ch then 0 else 1)}
      writes
        | sent ch = do
            nodeMove g (base ch' + nRow) root (chatKey ch') animDefault
            writeTime g ch'
            writePreview g ch'
            if unread ch' == 1 then writeBadge g ch' animDefault else writeBadgeText g ch'
            writeA11y g ch'
        | otherwise = writeRow g ch' animDefault >> writeList g m'
  pure (m', writes)

markRead :: Gen -> Int -> IO ()
markRead g c = change g (tEvent g) $ \m -> case IM.lookup c (chats m) of
  Just ch
    | alive ch && sent ch && unread ch > 0 ->
        let ch' = ch {unread = 0}
         in Just (m {chats = IM.insert c ch' (chats m)}, nodeDrop g (base ch' + nBadge) animDefault >> writeA11y g ch')
  _ -> Nothing

removeChat :: Gen -> Int -> Timing -> IO ()
removeChat g c t = change g t $ \m -> do
  ch <- IM.lookup c (chats m)
  _ <- M.lookup (chatKey ch) (order m)
  let m' = m {chats = IM.insert c ch {alive = False} (chats m), order = M.delete (chatKey ch) (order m), sentCount = sentCount m - (if sent ch then 1 else 0)}
  pure (m', when (sent ch) (nodeDrop g (base ch + nRow) animDefault) >> writeList g m')

insertChat :: Gen -> Timing -> IO ()
insertChat g t = change g t $ \m ->
  let c = chatCount m
      stamp' = stamp m + 1
      clock' = clock m + 1
      ch = (newChat c (keyBase - stamp') clock' 1) {sent = True}
      m' = m {chats = IM.insert c ch (chats m), chatCount = c + 1, order = M.insert (chatKey ch) c (order m), sentCount = sentCount m + 1, stamp = stamp', clock = clock'}
   in if c >= capacity then Nothing else Just (m', writeRow g ch animDefault >> writeList g m')

chatOf :: Gen -> Word32 -> IO Int
chatOf g node
  | node < 16 = pure (-1)
  | otherwise = do
      m <- readIORef (model g)
      let c = fromIntegral ((node - 16) `quot` 16)
      pure $ case IM.lookup c (chats m) of
        Just ch | alive ch -> c
        _ -> -1

event :: Gen -> Word16 -> Word32 -> Word32 -> Word32 -> IO ()
event g op node a b
  | op == evTap = do
      c <- chatOf g node
      say g (printf "hs tap seen: node %d action %d chat %d" node a c)
      when (c >= 0) $ markRead g c
  | op == evAction = do
      c <- chatOf g node
      say g (printf "hs accessibility action seen: node %d action %d chat %d" node a c)
      when (c >= 0 && a == a11yRead) $ markRead g c
      when (c >= 0 && a == a11yDelete) $ removeChat g c (tEvent g)
      when (c >= 0 && a == a11yPin) $ newMessage g c (tEvent g)
  | op == evRange = growRange g (fromIntegral b)
  | op == evCommand = do
      when (a == cmdBurst) $ modifyIORef' (model g) (\m -> m {burst = 100})
      when (a == cmdChurn) $ modifyIORef' (model g) (\m -> m {churn = 40})
      when (a == cmdStop) $ modifyIORef' (model g) (\m -> m {running = False})
      when (a == cmdReport) $ reportAll g
      say g (printf "hs command %d" a)
  | otherwise = pure ()

handleEvents :: Gen -> IO ()
handleEvents g = do
  b <- streamTakeEvents (stream g)
  unless (b == nullPtr) $ do
    used <- peekByteOff b 16 :: IO Word32
    let end = 40 + fromIntegral used
        go off = when (off < end) $ do
          op <- peekByteOff b off
          size <- peekByteOff b (off + 2) :: IO Word16
          node <- peekByteOff b (off + 4)
          a <- peekByteOff b (off + 8)
          v <- peekByteOff b (off + 12)
          event g op node a v
          go (off + fromIntegral size)
    go 40
    streamReturn b

tick :: Gen -> IO ()
tick g = do
  modifyIORef' (model g) (\m -> m {ticks = ticks m + 1})
  handleEvents g
  m <- readIORef (model g)
  when (burst m > 0) $ do
    let r1 = nextRandom (rng m)
        r2 = nextRandom r1
        i = if r1 `rem` 10 < 7 then r2 `rem` 20 else r2 `rem` fromIntegral (M.size (order m))
    writeIORef (model g) $! m {rng = r2}
    newMessage g (orderAt m (fromIntegral i)) (tBurst g)
    modifyIORef' (model g) (\m' -> m' {burst = burst m' - 1})
    when (burst m == 1) $ report g (tBurst g)
  m2 <- readIORef (model g)
  when (churn m2 > 0 && ticks m2 `rem` 10 == 0) $ do
    if churn m2 `rem` 2 == 0
      then insertChat g (tChurn g)
      else do
        let r = nextRandom (rng m2)
        writeIORef (model g) $! m2 {rng = r}
        removeChat g (orderAt m2 (1 + fromIntegral (r `rem` 8))) (tChurn g)
    modifyIORef' (model g) (\m' -> m' {churn = churn m' - 1})
    when (churn m2 == 1) $ report g (tChurn g)
  when (ticks m2 `rem` 1000 == 0) $ report g (tRange g) >> report g (tEvent g)

sorted :: IOUArray Int Word64 -> Int -> IO [Word64]
sorted a n = sort <$> forM [0 .. n - 1] (readArray a)

percentiles :: Double -> [Word64] -> String
percentiles unit xs = printf "mean %.1f p50 %.1f p90 %.1f p99 %.1f max %.1f" mean (at 0.5) (at 0.9) (at 0.99) (at 1)
  where
    n = length xs
    mean = fromIntegral (sum xs) / fromIntegral n / unit :: Double
    at :: Double -> Double
    at q = fromIntegral (xs !! max 0 (ceiling (q * fromIntegral n) - 1)) / unit

report :: Gen -> Timing -> IO ()
report g t = do
  n <- readIORef (count t)
  when (n > 0) $ do
    let k = min n samples
    ws <- sorted (writeNs t) k
    cs <- sorted (changeNs t) k
    es <- sorted (endNs t) k
    as <- sorted (allocated t) k
    collected <- readIORef (collections t)
    gs <- sorted (collectionNs t) (min collected samples)
    moves <- readIORef (migrated t)
    used <- readIORef (cpus t)
    let pauses = if null gs then "none" else percentiles 1e6 gs <> " ms"
    say g $ printf "hs writes %s: %d transactions; writes %s us; change %s us; allocated %s bytes; with a collection %d, collection %s; end %s us; cpus 0x%x, moved between cpus %d" (timingName t) n (percentiles 1e3 ws) (percentiles 1e3 cs) (percentiles 1 as) collected pauses (percentiles 1e3 es) used moves
    writeIORef (count t) 0
    writeIORef (collections t) 0
    writeIORef (migrated t) 0
    writeIORef (cpus t) 0

reportAll :: Gen -> IO ()
reportAll g = do
  mapM_ (report g) [tOpen g, tRange g, tBurst g, tChurn g, tEvent g]
  when (statsOn g) $ do
    s <- getRTSStats
    let ms v = fromIntegral v / 1e6 :: Double
    say g $
      printf
        "hs runtime: collections %d, major %d, elapsed in collections %.2f ms, longest nonmoving sync %.2f ms, nonmoving marking %.2f ms, allocated %d bytes, max live %d bytes, max memory in use %d bytes"
        (gcs s)
        (major_gcs s)
        (ms (gc_elapsed_ns s))
        (ms (nonmoving_gc_sync_max_elapsed_ns s))
        (ms (nonmoving_gc_elapsed_ns s))
        (allocated_bytes s)
        (max_live_bytes s)
        (max_mem_in_use_bytes s)

loop :: Gen -> IO ()
loop g = do
  openList g
  start <- getMonotonicTimeNSec
  let next deadline = do
        m <- readIORef (model g)
        when (running m) $ do
          now <- getMonotonicTimeNSec
          when (deadline > now) $ threadDelay (fromIntegral ((deadline - now) `quot` 1000))
          tick g
          next (deadline + 10_000_000)
  next (start + 10_000_000)

genNew :: Word32 -> FunPtr Log -> IO (StablePtr Gen)
genNew s l = newGen s l >>= newStablePtr

genOpen :: StablePtr Gen -> IO ()
genOpen p = deRefStablePtr p >>= openList

genTick :: StablePtr Gen -> IO ()
genTick p = deRefStablePtr p >>= tick

genStart :: Word32 -> FunPtr Log -> IO (StablePtr Gen)
genStart s l = do
  g <- newGen s l
  _ <- forkOS $ do
    pinned <- pinLittle
    say g (printf "hs pinned to %d cpus" (fromIntegral pinned :: Int))
    r <- try (loop g) :: IO (Either SomeException ())
    either (say g . ("hs error: " <>) . displayException) pure r
  newStablePtr g

genStop :: StablePtr Gen -> IO ()
genStop p = deRefStablePtr p >>= \g -> modifyIORef' (model g) (\m -> m {running = False})
