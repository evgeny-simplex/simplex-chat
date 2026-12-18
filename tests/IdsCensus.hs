{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TupleSections #-}

module IdsCensus (idsCensusRole) where

import ChatClient (TestCC (termQ), createDatabase, createTestChat, insertUser, smpServerCfg, testCfg, testCoreOpts, testOpts, testPortsCfg, withSmpServer')
import ChatTests.DBUtils (TestParams (TestParams))
import ChatTests.Utils (aliceProfile, bobProfile, cathProfile, danProfile, eveProfile, send)
import Control.Concurrent (MVar, forkIO, myThreadId, newMVar, threadDelay, withMVar)
import Control.Concurrent.STM
import Control.Exception (evaluate)
import Control.Monad
import Control.Monad.Except (runExceptT)
import Data.Aeson ((.=))
import qualified Data.Aeson as J
import qualified Data.ByteString.Char8 as B
import qualified Data.ByteString.Lazy.Char8 as LB
import Data.ByteString.Unsafe (unsafePackCString)
import Data.Char (isAlphaNum, toLower)
import Data.Maybe (fromMaybe, listToMaybe)
import Data.String (fromString)
import qualified Data.Text as T
import qualified Data.Text.IO as T
import Data.Time.Clock (diffUTCTime, getCurrentTime)
import Database.SQLite.Simple (Only (..))
import Data.Word (Word64)
import Foreign.C.String (CString, newCString, withCString)
import Foreign.Marshal.Alloc (free, mallocBytes)
import Foreign.Ptr (Ptr)
import Foreign.StablePtr (StablePtr, freeStablePtr, newStablePtr)
import GHC.Conc.Sync (ThreadId, listThreads)
import Foreign.Storable (peekElemOff)
import Simplex.Chat (newChatController)
import Simplex.Chat.Controller (ChatController, ChatDatabase (..))
import Simplex.Chat.Mobile (cChatRecvMsgWait, cChatSendCmd)
import Simplex.Chat.Options (ChatOpts (coreOptions, markRead), CoreChatOpts (dbOptions, tbqSize))
import Simplex.Chat.Options.DB (ChatDbOpts (trackQueries))
import Simplex.Chat.Store (withTransaction)
import Simplex.Chat.Store.Profiles (createUserRecordAt)
import Simplex.Chat.Types (AgentUserId (..))
import Simplex.Messaging.Agent.Store.Common (DBStore)
import qualified Simplex.Messaging.Agent.Store.DB as DB
import Simplex.Messaging.Server.Env.STM (ServerConfig (msgQueueQuota), defaultMsgQueueQuota)
import qualified Simplex.Messaging.TMap as TM
import System.Directory (createDirectoryIfMissing)
import System.Environment (getEnvironment, getExecutablePath, lookupEnv)
import System.FilePath ((</>))
import System.IO
import System.Mem (performBlockingMajorGC)
import System.Process (CreateProcess (..), StdStream (..), createProcess, proc)
import System.Timeout (timeout)

foreign import ccall unsafe "ids_last_gc_major" c_lastGcMajor :: IO Int

foreign import ccall unsafe "ids_block_census" c_blockCensus :: CString -> Ptr Word64 -> IO Int

foreign import ccall unsafe "ids_reach" c_reach :: StablePtr ChatController -> StablePtr [ThreadId] -> StablePtr ThreadId -> CString -> CString -> Ptr Word64 -> IO Int

blockStatNames :: [J.Key]
blockStatNames =
  [ "small_blocks",
    "small_filled",
    "small_arrays",
    "small_array_bytes",
    "small_unparsed",
    "pinned_large",
    "pinned_large_blocks",
    "large_arr_words",
    "large_arr_words_blocks",
    "large_other",
    "large_other_blocks",
    "gcs",
    "major_gcs",
    "gc_gen",
    "live_bytes",
    "large_objects_bytes",
    "mem_in_use_bytes",
    "block_fragmentation_bytes",
    "generations",
    "nonmoving"
  ]

reachStatNames :: [J.Key]
reachStatNames =
  [ "closures",
    "pinned_arrays",
    "pinned_bytes",
    "unpinned_arrays",
    "unpinned_bytes",
    "labels",
    "pap_ap",
    "skipped",
    "weak",
    "tso_stack"
  ]

idsCensusRole :: String -> IO ()
idsCensusRole censusRole = do
  hSetBuffering stdout LineBuffering
  pBase <- maybe 17000 read <$> lookupEnv "CENSUS_PORT_BASE"
  let dir = "tests/tmp/census"
  createDirectoryIfMissing True dir
  cqs <- TM.emptyIO
  aqs <- TM.emptyIO
  let ps = TestParams dir pBase False cqs aqs
  case censusRole of
    "server" -> runServer ps
    "peer" -> runPeer ps
    _ -> runMeasured ps

runServer :: TestParams -> IO ()
runServer ps =
  withSmpServer' (smpServerCfg ps) {msgQueueQuota = defaultMsgQueueQuota} $ do
    putStrLn "ready"
    void $ evaluate . length =<< getContents

runPeer :: TestParams -> IO ()
runPeer ps = do
  bob <- createTestChat ps testCfg testOpts "bob" False bobProfile
  members <- forM [("cath", cathProfile), ("dan", danProfile), ("eve", eveProfile)] $ \(name, p) -> (name,) <$> createTestChat ps testCfg testOpts name False p
  let peers = ("bob", bob) : members
  forM_ peers $ \(name, cc) -> forkIO . forever $ do
    line <- atomically $ readTQueue (termQ cc)
    when ("error" `B.isInfixOf` B.pack (map toLower line)) $ hPutStrLn stderr $ name <> "> " <> take 200 line
  forM_ members $ \(_, cc) -> send cc "/set accept group invitations on"
  putStrLn "ready"
  let loop = do
        eof <- isEOF
        unless eof $ do
          line <- getLine
          case words line of
            ["join", name, link] -> forM_ (lookup name peers) $ \cc -> send cc ("/c " <> link)
            ["send-contacts", n] -> forM_ [0 .. read n - 1 :: Int] $ \k -> send bob ("@" <> contactName "alice" k <> " hello from bob")
            ["send-groups", g] -> forM_ members $ \(name, cc) -> forM_ [1 .. read g :: Int] $ \i -> send cc ("#g" <> show i <> " hello from " <> name)
            ["quit"] -> pure ()
            _ -> hPutStrLn stderr ("peer: " <> line)
          putStrLn "ok"
          unless (line == "quit") loop
  loop

contactName :: String -> Int -> String
contactName name k = if k == 0 then name else name <> "_" <> show k

data Peer = Peer {peerIn :: Handle, peerOut :: Handle, peerLock :: MVar ()}

spawnRole :: String -> IO Peer
spawnRole r = do
  exe <- getExecutablePath
  environment <- filter ((/= "IDS_CENSUS") . fst) <$> getEnvironment
  (Just hIn, Just hOut, _, _) <- createProcess (proc exe []) {env = Just (("IDS_CENSUS", r) : environment), std_in = CreatePipe, std_out = CreatePipe}
  hSetBuffering hIn LineBuffering
  ready <- hGetLine hOut
  unless (ready == "ready") $ error (r <> ": " <> ready)
  Peer hIn hOut <$> newMVar ()

peerCmd :: Peer -> String -> IO ()
peerCmd Peer {peerIn, peerOut, peerLock} line = withMVar peerLock $ \_ -> do
  hPutStrLn peerIn line
  r <- hGetLine peerOut
  unless (r == "ok") $ hPutStrLn stderr ("peer: " <> line <> ": " <> r)

data Counters = Counters
  { connected :: TVar Int,
    joined :: TVar Int,
    rcvMsgs :: TVar Int,
    sndSent :: TVar Int,
    sndRcvd :: TVar Int,
    errors :: TVar Int
  }

countOcc :: B.ByteString -> B.ByteString -> Int
countOcc pat = go 0
  where
    go n s = case B.breakSubstring pat s of
      (_, rest)
        | B.null rest -> n
        | otherwise -> go (n + 1) (B.drop (B.length pat) rest)

classify :: Counters -> B.ByteString -> IO ()
classify Counters {connected, joined, rcvMsgs, sndSent, sndRcvd, errors} s
  | "\"type\":\"contactConnected\"" `B.isInfixOf` s = add connected 1
  | "\"type\":\"joinedGroupMember\"" `B.isInfixOf` s = add joined 1
  | "\"type\":\"newChatItems\"" `B.isInfixOf` s = add rcvMsgs $ countOcc "\"type\":\"rcvMsgContent\"" s
  | "\"type\":\"chatItemsStatusesUpdated\"" `B.isInfixOf` s = do
      add sndSent $ countOcc "\"type\":\"sndSent\"" s
      add sndRcvd $ countOcc "\"type\":\"sndRcvd\"" s
  | "{\"error\"" `B.isPrefixOf` s = do
      add errors 1
      B.hPutStrLn stderr $ "alice> " <> B.take 300 s
  | otherwise = pure ()
  where
    add v n = when (n > 0) $ atomically $ modifyTVar' v (+ n)

waitCount :: String -> TVar Int -> Int -> IO ()
waitCount what v n =
  timeout 1200000000 (atomically $ readTVar v >>= \x -> unless (x >= n) retry) >>= \case
    Just () -> pure ()
    Nothing -> readTVarIO v >>= \x -> hPutStrLn stderr ("timeout: " <> what <> " " <> show x <> " of " <> show n)

sendCmdResponse :: StablePtr ChatController -> String -> IO B.ByteString
sendCmdResponse sp cmd = do
  c <- newCString cmd
  r <- cChatSendCmd sp c
  s <- B.packCString r
  free c
  free r
  pure s

sendCmd :: StablePtr ChatController -> String -> IO ()
sendCmd sp cmd = do
  r <- sendCmdResponse sp cmd
  when ("{\"error\"" `B.isPrefixOf` r) $ B.hPutStrLn stderr $ "alice " <> B.pack cmd <> ": " <> B.take 300 r

jsonStringField :: B.ByteString -> B.ByteString -> Maybe B.ByteString
jsonStringField key s = case B.breakSubstring ("\"" <> key <> "\":\"") s of
  (_, rest)
    | B.null rest -> Nothing
    | otherwise -> Just $ B.takeWhile (/= '"') $ B.drop (B.length key + 4) rest

majorGC :: IO ()
majorGC = go (50 :: Int)
  where
    go n = do
      performBlockingMajorGC
      major <- c_lastGcMajor
      when (major == 0 && n > 0) $ threadDelay 20000 >> go (n - 1)

residentKiB :: IO (Maybe Int)
residentKiB = do
  status <- B.lines <$> B.readFile "/proc/self/status"
  pure $ listToMaybe [kib | l <- status, ["VmRSS:", x, "kB"] <- [B.words l], Just (kib, _) <- [B.readInt x]]

readStats :: Ptr Word64 -> Int -> IO [Word64]
readStats p n = mapM (peekElemOff p) [0 .. n - 1]

dumpChatIds :: DBStore -> FilePath -> IO ()
dumpChatIds st path = do
  cols <- withTransaction st $ \conn -> DB.query_ conn "SELECT m.name, p.name FROM sqlite_master m JOIN pragma_table_info(m.name) p WHERE m.type = 'table' AND p.type = 'BLOB'" :: IO [(T.Text, T.Text)]
  rows <- forM cols $ \(tbl, col) -> do
    let q = "SELECT hex(\"" <> T.unpack col <> "\") FROM \"" <> T.unpack tbl <> "\" WHERE \"" <> T.unpack col <> "\" IS NOT NULL AND length(\"" <> T.unpack col <> "\") <= 64"
    hexes <- withTransaction st $ \conn -> DB.query_ conn (fromString q) :: IO [Only T.Text]
    pure [T.concat [tbl, ".", col, "\t", h] | Only h <- hexes]
  T.writeFile path . T.unlines $ concat rows

runMeasured :: TestParams -> IO ()
runMeasured ps = do
  nContacts <- maybe 300 read <$> lookupEnv "CENSUS_CONTACTS"
  nGroups <- maybe 60 read <$> lookupEnv "CENSUS_GROUPS"
  outDir <- fromMaybe "results" <$> lookupEnv "CENSUS_OUT"
  label <- fromMaybe "" <$> lookupEnv "CENSUS_LABEL"
  createDirectoryIfMissing True outDir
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
  cs@Counters {connected, joined, rcvMsgs, sndSent, sndRcvd, errors} <- Counters <$> newTVarIO 0 <*> newTVarIO 0 <*> newTVarIO 0 <*> newTVarIO 0 <*> newTVarIO 0 <*> newTVarIO 0
  _ <- forkIO . forever $ do
    p <- cChatRecvMsgWait sp 1000000
    s <- unsafePackCString p
    unless (B.null s) $ classify cs s
    free p
  _ <- forkIO . forever $ do
    threadDelay 30000000
    counts <- mapM readTVarIO [connected, joined, rcvMsgs, sndSent, sndRcvd, errors]
    hPutStrLn stderr $ "counters connected, joined, rcvMsgs, sndSent, sndRcvd, errors: " <> show counts
  started <- getCurrentTime
  statsP <- mallocBytes (8 * 64)
  let census state = forM_ [(state, False), (state <> " again", True)] $ \(state', walk) -> do
        majorGC
        rss <- residentKiB
        let slug = map (\ch -> if isAlphaNum ch then ch else '-') state'
            blocksPath = if walk then outDir </> slug <> ".blocks.tsv" else ""
        n <- withCString blocksPath $ \p -> c_blockCensus p statsP
        blockStats <- readStats statsP n
        reachStats <-
          if walk
            then do
              threads <- listThreads
              _ <- evaluate (length threads)
              tsp <- newStablePtr threads
              ssp <- newStablePtr =<< myThreadId
              rs <- withCString (outDir </> slug <> ".labels.tsv") $ \labelsPath -> withCString (outDir </> slug <> ".arrays.tsv") $ \arraysPath ->
                c_reach sp tsp ssp labelsPath arraysPath statsP >>= readStats statsP
              freeStablePtr tsp
              freeStablePtr ssp
              dumpChatIds chatStore (outDir </> slug <> ".dbids.tsv")
              pure rs
            else pure []
        counts <- mapM readTVarIO [connected, joined, rcvMsgs, sndSent, sndRcvd, errors]
        now <- getCurrentTime
        LB.appendFile (outDir </> "census.jsonl") $
          J.encode
            ( J.object
                [ "label" .= label,
                  "state" .= state',
                  "slug" .= slug,
                  "contacts" .= nContacts,
                  "groups" .= nGroups,
                  "seconds" .= (realToFrac (diffUTCTime now started) :: Double),
                  "rss_kib" .= rss,
                  "counters" .= counts,
                  "rts" .= J.object (zipWith (.=) blockStatNames blockStats),
                  "reach" .= J.object (zipWith (.=) reachStatNames reachStats)
                ]
            )
            <> "\n"
        putStrLn $ "census " <> state'
      settle s = threadDelay (s * 1000000)
  sendCmd sp "/_start"
  settle 5
  census "K0 started"
  forM_ [0 .. nContacts - 1] $ \_ -> do
    inv <- sendCmdResponse sp "/c"
    case jsonStringField "connFullLink" inv of
      Just link -> peerCmd peer ("join bob " <> B.unpack link)
      Nothing -> B.hPutStrLn stderr $ "no link: " <> B.take 300 inv
  waitCount "contactConnected" connected nContacts
  forM_ ["cath", "dan", "eve"] $ \m -> do
    inv <- sendCmdResponse sp "/c"
    forM_ (jsonStringField "connFullLink" inv) $ \link -> peerCmd peer ("join " <> m <> " " <> B.unpack link)
  waitCount "contactConnected" connected (nContacts + 3)
  forM_ [1 .. nGroups] $ \g -> do
    sendCmd sp ("/g g" <> show g)
    forM_ ["cath", "dan", "eve"] $ \m -> sendCmd sp ("/a #g" <> show g <> " @" <> m)
  waitCount "joinedGroupMember" joined (3 * nGroups)
  settle 30
  census "K1 contacts and groups made"
  sendCmd sp "/_stop"
  settle 5
  sendCmd sp "/_start"
  settle 30
  census "K2 restarted"
  m0 <- readTVarIO rcvMsgs
  peerCmd peer ("send-contacts " <> show nContacts)
  peerCmd peer ("send-groups " <> show nGroups)
  waitCount "rcvMsgContent" rcvMsgs (m0 + nContacts + 3 * nGroups)
  settle 10
  census "K3 received"
  s0 <- readTVarIO sndRcvd
  forM_ [0 .. nContacts - 1] $ \k -> sendCmd sp ("@" <> contactName "bob" k <> " hello from alice")
  forM_ [1 .. nGroups] $ \g -> sendCmd sp ("#g" <> show g <> " hello from alice")
  waitCount "sndRcvd" sndRcvd (s0 + nContacts)
  settle 10
  census "K4 sent"
  addr <- sendCmdResponse sp "/ad"
  sendCmd sp "/auto_accept on"
  c0 <- readTVarIO connected
  forM_ (jsonStringField "connFullLink" addr) $ \link -> forM_ ["bob", "cath", "dan", "eve"] $ \m -> peerCmd peer ("join " <> m <> " " <> B.unpack link)
  waitCount "contactConnected via address" connected (c0 + 4)
  j0 <- readTVarIO joined
  glink <- sendCmdResponse sp "/create link #g1"
  forM_ (jsonStringField "connFullLink" glink) $ \link -> peerCmd peer ("join bob " <> B.unpack link)
  waitCount "joinedGroupMember via group link" joined (j0 + 1)
  forM_ [0 .. min 20 nContacts - 1] $ \k -> sendCmd sp ("/call @" <> contactName "bob" k)
  settle 10
  census "K5 address, group link and calls"
  free statsP
  peerCmd peer "quit"
  hClose (peerIn server)
