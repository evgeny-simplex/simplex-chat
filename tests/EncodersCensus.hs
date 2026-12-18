{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE GADTs #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# OPTIONS_GHC -fno-full-laziness -fno-cse #-}

module EncodersCensus (encodersCensusRole) where

import ChatClient (TestCC (termQ), createDatabase, createTestChat, insertUser, smpServerCfg, testCfg, testCoreOpts, testOpts, testPortsCfg, withSmpServer')
import ChatTests.DBUtils (TestParams (TestParams))
import ChatTests.Utils (aliceProfile, bobProfile, send)
import Control.Concurrent (MVar, forkIO, newMVar, threadDelay, withMVar)
import Control.Concurrent.STM
import Control.Exception (evaluate)
import Control.Monad
import Control.Monad.Except (runExceptT)
import Data.Aeson ((.=))
import qualified Data.Aeson as J
import qualified Data.ByteString.Char8 as B
import qualified Data.ByteString.Lazy.Char8 as LB
import Data.ByteString.Unsafe (unsafePackCString)
import Data.IORef
import Data.Maybe (fromMaybe)
import qualified Data.Text as T
import Data.Time.Clock (diffUTCTime, getCurrentTime)
import Data.Word (Word64)
import Foreign.C.String (newCString)
import Foreign.Marshal.Alloc (free, mallocBytes)
import Foreign.Ptr (Ptr)
import Foreign.StablePtr (StablePtr, newStablePtr)
import Foreign.Storable (peekElemOff)
import GHC.Stats (RTSStats (..), getRTSStats)
import Simplex.Chat (newChatController)
import Simplex.Chat.Controller (ChatController, ChatDatabase (..))
import Simplex.Chat.Messages (SndMessage (..))
import Simplex.Chat.Messages.Batch (BatchMode (..), MsgBatch (..), batchMessages)
import Simplex.Chat.Mobile (cChatRecvMsgWait, cChatSendCmd)
import Simplex.Chat.Options (ChatOpts (coreOptions, markRead), CoreChatOpts (dbOptions, tbqSize))
import Simplex.Chat.Options.DB (ChatDbOpts (trackQueries))
import Simplex.Chat.Protocol (AParsedMsg (..), ChatMessage (..), ChatMsgEvent (..), EncodedChatMessage (..), MsgContent (..), MsgEncoding (..), ParsedMsg (..), encodeChatMessage, maxEncodedMsgLength, mcSimple, parseChatMessages, supportedChatVRange)
import Simplex.Chat.Store (withTransaction)
import Simplex.Chat.Store.Profiles (createUserRecordAt)
import Simplex.Chat.Types (AgentUserId (..), SharedMsgId (..))
import qualified Simplex.Messaging.Agent.Store.DB as DB
import Simplex.Messaging.Server.Env.STM (ServerConfig (msgQueueQuota), defaultMsgQueueQuota)
import qualified Simplex.Messaging.TMap as TM
import System.Directory (createDirectoryIfMissing)
import System.Environment (getEnvironment, getExecutablePath, lookupEnv)
import System.IO
import System.IO.Unsafe (unsafePerformIO)
import System.Mem (getAllocationCounter, performMajorGC, performMinorGC)
import System.Process (CreateProcess (..), StdStream (..), createProcess, proc)
import System.Timeout (timeout)

foreign import ccall unsafe "pinned_alloc_census" c_census :: Ptr Word64 -> IO Int

censusBuffer :: Ptr Word64
censusBuffer = unsafePerformIO $ mallocBytes (8 * 64)
{-# NOINLINE censusBuffer #-}

censusNames :: [J.Key]
censusNames =
  [ "gcs",
    "small_blocks",
    "small_filled",
    "small_arrays",
    "small_payload",
    "small_unparsed",
    "large_pinned",
    "large_pinned_filled",
    "large_pinned_blocks",
    "large_arr_words",
    "large_arr_words_filled",
    "large_arr_words_blocks",
    "large_other",
    "large_other_filled",
    "large_other_blocks",
    "allocated_bytes",
    "duplicates"
  ]

census :: IO [Integer]
census = do
  n <- c_census censusBuffer
  mapM (fmap toInteger . peekElemOff censusBuffer) [0 .. n - 1]

censusDelta :: [Integer] -> [Integer] -> J.Value
censusDelta c0 c1 = J.object $ zipWith (.=) censusNames $ zipWith (-) c1 c0

perUnit :: Int -> [Integer] -> [Integer] -> J.Value
perUnit n c0 c1 = J.object $ zipWith (\k d -> k .= (fromIntegral d / fromIntegral n :: Double)) censusNames $ zipWith (-) c1 c0

writeResult :: J.Value -> IO ()
writeResult v = do
  out <- fromMaybe "encoders-census.jsonl" <$> lookupEnv "CENSUS_OUT"
  label <- fromMaybe "" <$> lookupEnv "CENSUS_LABEL"
  LB.appendFile out $ J.encode (J.object ["label" .= label, "result" .= v]) <> "\n"

encodersCensusRole :: String -> IO ()
encodersCensusRole role = do
  hSetBuffering stdout LineBuffering
  pBase <- maybe 17000 read <$> lookupEnv "CENSUS_PORT_BASE"
  let dir = "tests/tmp/census"
  createDirectoryIfMissing True dir
  cqs <- TM.emptyIO
  aqs <- TM.emptyIO
  let ps = TestParams dir pBase False cqs aqs
  case role of
    "micro" -> runMicro
    "server" -> runServer ps
    "peer" -> runPeer ps
    _ -> runMeasured ps

micro :: [(J.Key, J.Value)] -> String -> Int -> IORef a -> (a -> IO Int) -> IO ()
micro attrs name k ref f = do
  _ <- readIORef ref >>= f
  performMajorGC
  a0 <- getAllocationCounter
  c0 <- census
  total <- loop 0 0
  c1 <- census
  a1 <- getAllocationCounter
  writeResult $
    J.object $
      [ "kind" .= ("micro" :: String),
        "name" .= name,
        "iterations" .= k,
        "result_bytes" .= (total `div` k),
        "alloc_bytes" .= (fromIntegral (a0 - a1) / fromIntegral k :: Double),
        "per_iteration" .= perUnit k c0 c1,
        "total" .= censusDelta c0 c1
      ]
        <> attrs
  putStrLn $ "micro " <> name <> " " <> show attrs
  where
    loop :: Int -> Int -> IO Int
    loop !i !acc
      | i >= k = pure acc
      | otherwise = do
          n <- readIORef ref >>= f
          loop (i + 1) (acc + n)

data ChatInputs = ChatInputs
  { ciMsg :: ChatMessage 'Json,
    ciBody :: B.ByteString,
    ciSndMsgs :: [SndMessage]
  }

runMicro :: IO ()
runMicro = do
  k <- maybe 1000 read <$> lookupEnv "CENSUS_K"
  forM_ [50, 11000 :: Int] $ \textLen -> do
    let msg = ChatMessage {chatVRange = supportedChatVRange, msgId = Just (SharedMsgId "\1\2\3\4\5\6\7\8\9\10\11\12"), chatMsgEvent = XMsgNew (mcSimple (MCText (T.replicate textLen "a")))}
    body <- case encodeChatMessage maxEncodedMsgLength msg of
      ECMEncoded b -> pure b
      ECMLarge -> error "large message"
    let sndMsg i = SndMessage {msgId = i, sharedMsgId = SharedMsgId "\1\2\3\4\5\6\7\8\9\10\11\12", msgBody = body, signedMsg_ = Nothing}
        sndMsgs = if textLen < 1000 then map sndMsg [1, 2, 3] else [sndMsg 1]
    ref <- newIORef =<< evaluate ChatInputs {ciMsg = msg, ciBody = body, ciSndMsgs = sndMsgs}
    void $ evaluate (B.length body)
    let m = micro ["text_length" .= textLen, "body_length" .= B.length body]
    m "C01 encodeChatMessage XMsgNew (createSndMessages)" k ref $ \ChatInputs {ciMsg} -> case encodeChatMessage maxEncodedMsgLength ciMsg of
      ECMEncoded b -> evaluate (B.length b)
      ECMLarge -> pure (-1)
    m "C02 parseChatMessages (processAgentMessageConn MSG)" k ref $ \ChatInputs {ciBody} ->
      evaluate . sum $ map (\case Right (APMsg _ (ParsedMsg _ _ ChatMessage {chatMsgEvent})) -> chatMsgEvent `seq` 1; Left _ -> 0 :: Int) (parseChatMessages ciBody)
    m "C03 batchMessages BMJson (batchSendConnMessagesB)" k ref $ \ChatInputs {ciSndMsgs} ->
      evaluate . sum $ map (\case Right (MsgBatch b _) -> B.length b; Left _ -> -1) (batchMessages BMJson maxEncodedMsgLength (map Right ciSndMsgs))

runServer :: TestParams -> IO ()
runServer ps =
  withSmpServer' (smpServerCfg ps) {msgQueueQuota = defaultMsgQueueQuota} $ do
    putStrLn "ready"
    void $ evaluate . length =<< getContents

runPeer :: TestParams -> IO ()
runPeer ps = do
  bob <- createTestChat ps testCfg testOpts "bob" False bobProfile
  _ <- forkIO . forever $ atomically (readTQueue $ termQ bob) >>= hPutStrLn stderr . ("bob> " <>) . take 160
  putStrLn "ready"
  let loop = do
        eof <- isEOF
        unless eof $ do
          line <- getLine
          case words line of
            ["join", link] -> send bob ("/c " <> link) >> putStrLn "ok"
            ["send", n, len] -> do
              replicateM_ (read n) $ send bob ("@alice " <> replicate (read len) 'b')
              putStrLn "ok"
            ["quit"] -> pure ()
            _ -> hPutStrLn stderr ("peer: " <> line)
          unless (line == "quit") loop
  loop

data Peer = Peer {peerIn :: Handle, peerOut :: Handle, peerLock :: MVar ()}

spawnRole :: String -> IO Peer
spawnRole role = do
  exe <- getExecutablePath
  environment <- filter ((/= "ENCODERS_CENSUS") . fst) <$> getEnvironment
  (Just hIn, Just hOut, _, _) <- createProcess (proc exe []) {env = Just (("ENCODERS_CENSUS", role) : environment), std_in = CreatePipe, std_out = CreatePipe}
  hSetBuffering hIn LineBuffering
  ready <- hGetLine hOut
  unless (ready == "ready") $ error (role <> ": " <> ready)
  Peer hIn hOut <$> newMVar ()

peerCmd :: Peer -> String -> IO ()
peerCmd Peer {peerIn, peerOut, peerLock} line = withMVar peerLock $ \_ -> do
  hPutStrLn peerIn line
  r <- hGetLine peerOut
  unless (r == "ok") $ hPutStrLn stderr ("peer: " <> line <> ": " <> r)

data Counters = Counters
  { connected :: TVar Int,
    rcvNew :: TVar Int,
    sndSent :: TVar Int,
    sndRcvd :: TVar Int
  }

countOcc :: B.ByteString -> B.ByteString -> Int
countOcc pat = go 0
  where
    go !n s = case B.breakSubstring pat s of
      (_, rest)
        | B.null rest -> n
        | otherwise -> go (n + 1) (B.drop (B.length pat) rest)

classify :: Counters -> B.ByteString -> IO ()
classify Counters {connected, rcvNew, sndSent, sndRcvd} s
  | "\"type\":\"contactConnected\"" `B.isInfixOf` s = add connected 1
  | "\"type\":\"newChatItems\"" `B.isInfixOf` s = add rcvNew $ countOcc "\"type\":\"rcvNew\"" s
  | "\"type\":\"chatItemsStatusesUpdated\"" `B.isInfixOf` s = do
      add sndSent $ countOcc "\"type\":\"sndSent\"" s
      add sndRcvd $ countOcc "\"type\":\"sndRcvd\"" s
  | otherwise = B.hPutStrLn stderr $ "alice> " <> B.take 200 s
  where
    add v n = when (n > 0) $ atomically $ modifyTVar' v (+ n)

waitCount :: String -> TVar Int -> Int -> IO ()
waitCount what v n =
  timeout 180000000 (atomically $ readTVar v >>= \x -> unless (x >= n) retry) >>= \case
    Just () -> pure ()
    Nothing -> readTVarIO v >>= \x -> hPutStrLn stderr ("timeout: " <> what <> " " <> show x <> " of " <> show n)

sendCmd :: StablePtr ChatController -> String -> IO ()
sendCmd sp cmd = do
  c <- newCString cmd
  r <- cChatSendCmd sp c
  free c
  free r

sendCmdResponse :: StablePtr ChatController -> String -> IO B.ByteString
sendCmdResponse sp cmd = do
  c <- newCString cmd
  r <- cChatSendCmd sp c
  s <- B.packCString r
  free c
  free r
  pure s

jsonStringField :: B.ByteString -> B.ByteString -> Maybe B.ByteString
jsonStringField key s = case B.breakSubstring ("\"" <> key <> "\":\"") s of
  (_, rest)
    | B.null rest -> Nothing
    | otherwise -> Just $ B.takeWhile (/= '"') $ B.drop (B.length key + 4) rest

runMeasured :: TestParams -> IO ()
runMeasured ps = do
  n <- maybe 50 read <$> lookupEnv "CENSUS_N"
  server <- spawnRole "server"
  peer <- spawnRole "peer"
  let opts = testOpts {coreOptions = testCoreOpts {dbOptions = (dbOptions testCoreOpts) {trackQueries = DB.TQSlow 5000}, tbqSize = 1024}, markRead = False}
  Right db@ChatDatabase {chatStore, agentStore} <- createDatabase ps (coreOptions opts) "alice"
  insertUser agentStore
  ts <- getCurrentTime
  Right user <- withTransaction chatStore $ \db' -> runExceptT $ createUserRecordAt db' (AgentUserId 1) False False aliceProfile True ts
  let (cfg, opts') = testPortsCfg ps testCfg opts
  Right cc <- newChatController db (Just user) cfg opts' False
  sp <- newStablePtr cc
  cs@Counters {connected, rcvNew, sndSent, sndRcvd} <- Counters <$> newTVarIO 0 <*> newTVarIO 0 <*> newTVarIO 0 <*> newTVarIO 0
  _ <- forkIO . forever $ do
    threadDelay 30000000
    counts <- mapM readTVarIO [connected, rcvNew, sndSent, sndRcvd]
    hPutStrLn stderr $ "counters connected, rcvNew, sndSent, sndRcvd: " <> show counts
  _ <- forkIO . forever $ do
    p <- cChatRecvMsgWait sp 1000000
    s <- unsafePackCString p
    unless (B.null s) $ classify cs s
    free p
  sendCmd sp "/_start"
  inv <- sendCmdResponse sp "/c"
  link <- maybe (error $ "no link: " <> B.unpack inv) pure $ jsonStringField "connFullLink" inv
  peerCmd peer ("join " <> B.unpack link)
  waitCount "contactConnected" connected 1
  threadDelay 3000000
  let sendTexts k len = do
        r0 <- readTVarIO sndRcvd
        replicateM_ k $ sendCmd sp ("@bob " <> replicate len 'a')
        waitCount "sndRcvd" sndRcvd (r0 + k)
      receiveTexts k len = do
        m0 <- readTVarIO rcvNew
        peerCmd peer ("send " <> show k <> " " <> show len)
        waitCount "rcvNew" rcvNew (m0 + k)
        threadDelay 3000000
      window :: String -> Int -> Int -> IO () -> IO ()
      window name len k action = do
        performMajorGC
        s0 <- getRTSStats
        c0 <- census
        t0 <- getCurrentTime
        action
        c1 <- census
        t1 <- getCurrentTime
        performMinorGC
        s1 <- getRTSStats
        writeResult $
          J.object
            [ "kind" .= ("window" :: String),
              "name" .= name,
              "text_length" .= len,
              "messages" .= k,
              "seconds" .= (realToFrac (diffUTCTime t1 t0) :: Double),
              "gcs_in_window" .= (gcs s1 - gcs s0),
              "allocated_bytes_per_message" .= (fromIntegral (allocated_bytes s1 - allocated_bytes s0) / fromIntegral k :: Double),
              "per_message" .= perUnit k c0 c1,
              "total" .= censusDelta c0 c1
            ]
        putStrLn $ "window " <> name <> " text=" <> show len
  sendTexts 5 50
  receiveTexts 5 50
  forM_ [50, 11000] $ \len -> do
    window "chat send, with the receipt" len n $ sendTexts n len
    window "chat receive, with the receipt sent" len n $ receiveTexts n len
  hPutStrLn (peerIn peer) "quit"
  hClose (peerIn server)
