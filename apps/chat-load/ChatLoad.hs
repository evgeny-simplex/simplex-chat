{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE GADTs #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TupleSections #-}
{-# OPTIONS_GHC -fno-warn-ambiguous-fields #-}

module Main (main) where

import Control.Concurrent (forkIO, threadDelay)
import Control.Concurrent.Async (forConcurrently, forConcurrently_)
import Control.Concurrent.MVar
import Control.Concurrent.STM
import Control.Exception (SomeException, catch)
import Control.Monad
import Data.Char (isAscii, isAlphaNum)
import Data.Int (Int64)
import Data.List.NonEmpty (NonEmpty (..))
import qualified Data.Map.Strict as M
import Data.Maybe (catMaybes, fromMaybe, isJust, isNothing)
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import qualified Data.Text.IO as TIO
import Data.Time.Clock.POSIX (getPOSIXTime)
import Options.Applicative (defaultPrefs, execParserPure, getParseResult, info)
import Simplex.Chat (defaultChatConfig)
import Simplex.Chat.Controller (ChatCommand (..), ChatConfig (..), ChatController (..), ChatEvent (..), ChatResponse (..), ComposedMessage (..), ConnectionPlan (..), GroupLinkPlan (..), SendRef (..))
import Simplex.Chat.Core (sendChatCmd, sendChatCmdStr, simplexChatCore)
import Simplex.Chat.Messages (AChat (..), AChatItem (..), CIMeta (..), Chat (..), ChatInfo (..), ChatItem (..), GroupChatScope (..), SChatType (..))
import Simplex.Chat.Messages.CIContent (SMsgDirection (..))
import Simplex.Chat.Operators (GroupRelay (..))
import Simplex.Chat.Options (chatOptsP)
import Simplex.Chat.Protocol (MsgContent (..), MsgPriority (..))
import Simplex.Chat.Types (BoolDef (..), Contact (..), GroupInfo (..), GroupLink (..), GroupMember (..), GroupMemberStatus (..), NewUser (..), Profile (..), User (..))
import Simplex.Chat.Types.Shared (GroupMemberRole (..), RelayStatus (..))
import Simplex.Messaging.Agent.Protocol (ACreatedConnLink (..), CreatedConnLink (..), SConnectionMode (..))
import Simplex.Messaging.Agent.Store.Shared (MigrationConfirmation (..))
import Simplex.Messaging.Encoding.String (strEncode)
import System.Directory (createDirectoryIfMissing, doesFileExist, renameFile)
import System.Environment (getArgs)
import System.Exit (die, exitSuccess)
import System.FilePath ((</>))
import System.IO
import System.Timeout (timeout)
import Text.Read (readMaybe)

type UserId = Int64

data Env = Env
  { kv :: M.Map String String,
    out :: FilePath,
    srv :: String,
    xftpSrv :: String,
    dbDir :: FilePath,
    lg :: TQueue Text,
    errCounts :: TVar (M.Map Text Int)
  }

data Node = Node
  { nIx :: Int,
    nCC :: ChatController,
    nLock :: MVar UserId,
    nWork :: TQueue (IO ()),
    nFirst :: User
  }

main :: IO ()
main = do
  hSetBuffering stdout LineBuffering
  getArgs >>= \case
    mode : kvs -> do
      let kv = M.fromList [(k, drop 1 v) | a <- kvs, let (k, v) = break (== '=') a]
      env <- newEnv kv
      logL env ["START", T.pack mode, tshow (M.toList kv)]
      case mode of
        "relay-owner" -> relayOwner env
        "relay-subs" -> relaySubs env
        "dir-admin" -> dirAdmin env
        "dir-owners" -> dirOwners env
        "dir-members" -> dirMembers env
        _ -> die $ "unknown mode " <> mode
    _ -> die "usage: chat-load <mode> key=value ..."

newEnv :: M.Map String String -> IO Env
newEnv kv = do
  let get k = fromMaybe (error $ "missing argument " <> k) $ M.lookup k kv
      out = get "out"
      dbDir = get "db"
  createDirectoryIfMissing True out
  createDirectoryIfMissing True dbDir
  lg <- newTQueueIO
  h <- openFile (out </> get "log") AppendMode
  hSetBuffering h (BlockBuffering Nothing)
  _ <- forkIO $ forever $ do
    ls <- atomically $ (:) <$> readTQueue lg <*> flushTQueue lg
    mapM_ (TIO.hPutStrLn h) ls
    hFlush h
  errCounts <- newTVarIO M.empty
  pure Env {kv, out, srv = get "server", xftpSrv = get "xftp", dbDir, lg, errCounts}

arg :: Env -> String -> String
arg Env {kv} k = fromMaybe (error $ "missing argument " <> k) $ M.lookup k kv

argI :: Env -> String -> Int -> Int
argI env k d = maybe d (\s -> fromMaybe (error $ "bad number " <> k) $ readMaybe s) $ M.lookup k (kv env)

nowMs :: IO Int64
nowMs = (\t -> round (t * 1000)) <$> getPOSIXTime

tshow :: Show a => a -> Text
tshow = T.pack . show

logL :: Env -> [Text] -> IO ()
logL env ws = nowMs >>= \t -> logAt env t ws

logAt :: Env -> Int64 -> [Text] -> IO ()
logAt Env {lg} t ws = atomically $ writeTQueue lg $ T.unwords (tshow t : ws)

logErr :: Show a => Env -> Text -> a -> IO ()
logErr env tag e = do
  c <- atomically $ stateTVar (errCounts env) $ \m -> let c = M.findWithDefault 0 tag m + 1 in (c, M.insert tag c m)
  when (c <= 20 || c `mod` 1000 == 0) $ logL env ["ERR", tag, tshow c, T.take 600 (tshow e)]

flushAndExit :: Env -> IO ()
flushAndExit env@Env {lg} = do
  errs <- readTVarIO (errCounts env)
  logL env ["ERRORS", tshow (M.toList errs)]
  logL env ["EXIT"]
  atomically $ isEmptyTQueue lg >>= check
  threadDelay 500000
  exitSuccess

incr :: TVar Int -> IO Int
incr v = atomically $ stateTVar v $ \c -> (c + 1, c + 1)

waitFile :: FilePath -> IO ()
waitFile f = do
  e <- doesFileExist f
  unless e $ threadDelay 500000 >> waitFile f

waitReadFile :: FilePath -> IO String
waitReadFile f = waitFile f >> readFile f

writeFileAtomic :: FilePath -> String -> IO ()
writeFileAtomic f s = writeFile (f <> ".tmp") s >> renameFile (f <> ".tmp") f

waitUntil :: Int -> IO Bool -> IO Bool
waitUntil secs cond = go (secs * 2)
  where
    go n = do
      ok <- cond
      if ok || n <= 0 then pure ok else threadDelay 500000 >> go (n - 1)

takeTimeout :: Int -> TMVar a -> IO (Maybe a)
takeTimeout secs v = timeout (secs * 1000000) $ atomically $ takeTMVar v

newLimiter :: Double -> IO (IO ())
newLimiter rate = do
  next <- newTVarIO =<< nowMs
  let step = round (1000 / rate) :: Int64
  pure $ do
    t <- nowMs
    slot <- atomically $ stateTVar next $ \n -> let s = max n t in (s, s + step)
    when (slot > t) $ threadDelay $ fromIntegral (slot - t) * 1000

startNode :: Env -> Int -> String -> (Node -> ChatEvent -> IO ()) -> IO Node
startNode env ix name handler = do
  let args = ["-d", dbDir env </> name, "-s", srv env, "--xftp-server", xftpSrv env, "--user-display-name", name, "-y"]
  opts <- maybe (die "bad chat options") pure $ getParseResult $ execParserPure defaultPrefs (info (chatOptsP "." "chat") mempty) args
  v <- newEmptyMVar
  _ <- forkIO $
    ( simplexChatCore cfg opts $ \u c -> do
        let User {userId} = u
        lock <- newMVar userId
        q <- newTQueueIO
        let n = Node {nIx = ix, nCC = c, nLock = lock, nWork = q, nFirst = u}
        _ <- forkIO $ forever $ join (atomically $ readTQueue q) `catch` \(e :: SomeException) -> logErr env "work" e
        putMVar v n
        forever $ do
          (_, r) <- atomically $ readTBQueue (outputQ c)
          case r of
            Right e -> handler n e `catch` \(ex :: SomeException) -> logErr env "handler" ex
            Left e -> logErr env "event" e
    )
      `catch` \(e :: SomeException) -> logErr env "node" e
  timeout 300000000 (takeMVar v) >>= maybe (die $ "node did not start: " <> name) pure
  where
    cfg = defaultChatConfig {confirmMigrations = MCYesUp, storeServiceAddress = Nothing}

withActive :: Node -> UserId -> IO (Either e ChatResponse) -> (ChatCommand -> IO (Either e ChatResponse)) -> IO (Either e ChatResponse)
withActive Node {nLock} uid action setActive = modifyMVar nLock $ \cur ->
  if cur == uid
    then (cur,) <$> action
    else
      setActive (APISetActiveUser uid Nothing) >>= \case
        Right _ -> (uid,) <$> action
        Left e -> pure (cur, Left e)

asUser :: Node -> UserId -> ChatCommand -> IO (Either String ChatResponse)
asUser n uid cmd = withActive n uid (showErr <$> sendChatCmd (nCC n) cmd) (fmap showErr . sendChatCmd (nCC n))

asUserStr :: Node -> UserId -> String -> IO (Either String ChatResponse)
asUserStr n uid s = withActive n uid (showErr <$> sendChatCmdStr (nCC n) s) (fmap showErr . sendChatCmd (nCC n))

showErr :: Show e => Either e a -> Either String a
showErr = either (Left . show) Right

enqueue :: Node -> IO () -> IO ()
enqueue n a = atomically $ writeTQueue (nWork n) a

createUsers :: Env -> Node -> String -> Int -> IO [User]
createUsers env n prefix count = do
  us <- forM [2 .. count] $ \i -> do
    let name = T.pack (prefix <> "u" <> show i)
        p = Profile {displayName = name, fullName = "", shortDescr = Nothing, description = Nothing, image = Nothing, contactLink = Nothing, preferences = Nothing, peerType = Nothing, badge = Nothing, contactDomain = Nothing}
    modifyMVar (nLock n) $ \cur ->
      sendChatCmd (nCC n) (CreateActiveUser NewUser {profile = Just p, pastTimestamp = False, userChatRelay = BoolDef False, clientService = BoolDef False}) >>= \case
        Right (CRActiveUser u@User {userId}) -> pure (userId, Just u)
        r -> logErr env "createUser" r >> pure (cur, Nothing)
  pure $ nFirst n : catMaybes us

textMsg :: Text -> ComposedMessage
textMsg t = ComposedMessage {fileSource = Nothing, quotedItemId = Nothing, msgContent = MCText t, mentions = M.empty, priority = MPNormal}

parseStamp :: Text -> Maybe (Text, Int64)
parseStamp t = case T.breakOn ":" t of
  (k, rest)
    | not (T.null rest), Just (c, _) <- T.uncons k, c == 'p' || c == 'm' -> (k,) <$> readMaybe (T.unpack $ T.drop 1 rest)
  _ -> Nothing

receipt :: Env -> Node -> UserId -> TVar Int -> AChatItem -> IO ()
receipt env n uid cnt = \case
  AChatItem SCTGroup SMDRcv (GroupChat GroupInfo {groupId} scope_) ChatItem {meta = CIMeta {itemText, forwardedByMember}}
    | isNothing scope_,
      Just (k, ts) <- parseStamp itemText -> do
        t <- nowMs
        void $ incr cnt
        logAt env t ["R", k, tshow (t - ts), tshow (nIx n), tshow uid, tshow groupId, if isJust forwardedByMember then "F" else "D"]
  _ -> pure ()

commonEvent :: Env -> ChatEvent -> IO ()
commonEvent env = \case
  CEvtChatErrors {chatErrors} -> mapM_ (logErr env "chatError") chatErrors
  CEvtMessageError {severity, errorMessage} -> logErr env "msgError" (severity, errorMessage)
  _ -> pure ()

statsLoop :: Env -> [(Text, TVar Int)] -> IO ()
statsLoop env counters = void $ forkIO $ forever $ do
  threadDelay 10000000
  vs <- mapM (\(k, v) -> (\c -> k <> "=" <> tshow c) <$> readTVarIO v) counters
  errs <- sum . M.elems <$> readTVarIO (errCounts env)
  logL env $ "STATS" : vs <> ["errors=" <> tshow errs]

joinedNow :: GroupMember -> Bool
joinedNow GroupMember {memberStatus} = memberStatus /= GSMemPendingApproval && memberStatus /= GSMemPendingReview

-- channel owner: creates the channel with the relay, then posts on a schedule
relayOwner :: Env -> IO ()
relayOwner env = do
  linkVar <- newEmptyTMVarIO
  intros <- newTVarIO 0
  n <- startNode env 0 "owner" $ \_ -> \case
    CEvtGroupLinkDataUpdated {groupLink = GroupLink {connLinkContact = CCLink _ sl_}, groupRelays} ->
      when (any (\GroupRelay {relayStatus} -> relayStatus == RSActive) groupRelays) $
        forM_ sl_ $ \sl -> atomically $ void $ tryPutTMVar linkVar (TE.decodeLatin1 $ strEncode sl)
    CEvtJoinedGroupMemberConnecting {} -> do
      c <- incr intros
      when (c `mod` 500 == 0) $ logL env ["INTRO", tshow c]
    e -> commonEvent env e
  statsLoop env [("intros", intros)]
  let User {userId = uid} = nFirst n
  asUserStr n uid ("/relays name=relay " <> arg env "relay") >>= either (logErr env "relays") (\_ -> logL env ["RELAYS-SET"])
  asUserStr n uid "/public group relays=1 #news" >>= either (logErr env "channel") (\_ -> logL env ["CHANNEL-CREATED"])
  link <- takeTimeout 600 linkVar >>= maybe (die "no channel link") pure
  writeFileAtomic (out env </> "link") (T.unpack link)
  logL env ["LINK", link]
  waitFile (out env </> "posts-go")
  readTVarIO intros >>= \c -> logL env ["POSTS-GO", tshow c]
  t0 <- nowMs
  let offsets = scheduleOffsets (arg env "schedule")
  forM_ (zip [1 :: Int ..] offsets) $ \(i, off) -> do
    t <- nowMs
    when (t0 + off > t) $ threadDelay $ fromIntegral (t0 + off - t) * 1000
    ts <- nowMs
    r <- asUserStr n uid ("#news p" <> show i <> ":" <> show ts)
    te <- nowMs
    either (logErr env "post") (\_ -> logL env ["POST", tshow i, tshow ts, tshow (te - ts)]) r
  logL env ["POSTS-DONE"]
  writeFileAtomic (out env </> "posts-done") ""
  waitFile (out env </> "stop")
  flushAndExit env

-- "3@20000,10@1000,5@0": count@interval_ms, offsets from the first post
scheduleOffsets :: String -> [Int64]
scheduleOffsets s = scanl (+) 0 $ take (length intervals - 1) intervals
  where
    intervals = concatMap phase $ T.splitOn "," (T.pack s)
    phase p = case T.splitOn "@" p of
      [c, i] -> replicate (read $ T.unpack c) (read $ T.unpack i)
      _ -> error $ "bad schedule " <> s

-- channel subscribers: shard of nodes with many users each
relaySubs :: Env -> IO ()
relaySubs env = do
  let shard = arg env "shard"
  joined <- newTVarIO 0
  started <- newTVarIO 0
  received <- newTVarIO 0
  let handler n = \case
        CEvtUserJoinedGroup {user = User {userId}, groupInfo = GroupInfo {groupId, membership}}
          | joinedNow membership -> do
              void $ incr joined
              logL env ["JD", tshow (nIx n), tshow userId, tshow groupId]
        CEvtNewChatItems {user = User {userId}, chatItems} -> forM_ chatItems $ receipt env n userId received
        e -> commonEvent env e
  nodes <- forConcurrently [1 .. argI env "nodes" 1] $ \i -> do
    let name = "s" <> shard <> "n" <> show i
    n <- startNode env i name handler
    us <- createUsers env n name (argI env "users" 1)
    pure (n, us)
  let total = sum $ map (length . snd) nodes
  logL env ["USERS", tshow total]
  writeFileAtomic (out env </> ("ready-" <> shard)) (show total)
  statsLoop env [("started", started), ("joined", joined), ("received", received)]
  link <- trim <$> waitReadFile (out env </> "link")
  limiter <- newLimiter (read $ arg env "rate")
  forConcurrently_ nodes $ \(n, us) -> forM_ us $ \u -> do
    limiter
    void $ incr started
    joinChannel env n u link
  void $ waitUntil (argI env "jointimeout" 900) $ (>= total) <$> readTVarIO joined
  j <- readTVarIO joined
  logL env ["JOINED-ALL", tshow j, tshow total]
  writeFileAtomic (out env </> ("joined-" <> shard)) (show j <> " " <> show total)
  waitFile (out env </> "stop")
  flushAndExit env

joinChannel :: Env -> Node -> User -> String -> IO ()
joinChannel env n User {userId} link = do
  t0 <- nowMs
  asUserStr n userId ("/_connect plan " <> show userId <> " " <> link) >>= \case
    Right (CRConnectionPlan _ (ACCL SCMContact ccLink) _ _ (CPGroupLink GLPOk {groupSLinkData_ = Just sld} _)) ->
      asUser n userId (APIPrepareGroup userId ccLink False Nothing sld) >>= \case
        Right (CRNewPreparedChat _ (AChat SCTGroup (Chat (GroupChat GroupInfo {groupId} _) _ _))) ->
          asUser n userId (APIConnectPreparedGroup groupId False Nothing Nothing) >>= \case
            Right CRStartedConnectionToGroup {} -> do
              t1 <- nowMs
              logAt env t1 ["JS", tshow (nIx n), tshow userId, tshow groupId, tshow (t1 - t0)]
            r -> logErr env "connectGroup" r
        r -> logErr env "prepareGroup" r
    r -> logErr env "connectPlan" r

-- directory super user: connects to the directory and approves every registration
dirAdmin :: Env -> IO ()
dirAdmin env = do
  ctV <- newEmptyTMVarIO
  approvals <- newTVarIO 0
  n <- startNode env 0 "admin" $ \n -> \case
    CEvtContactConnected {contact = Contact {contactId}} -> atomically $ void $ tryPutTMVar ctV contactId
    CEvtNewChatItems {user = User {userId}, chatItems} -> forM_ chatItems $ \case
      AChatItem SCTDirect SMDRcv (DirectChat Contact {contactId}) ChatItem {meta = CIMeta {itemText}}
        | "/approve " `T.isPrefixOf` itemText -> enqueue n $ do
            r <- asUser n userId (APISendMessages (SRDirect contactId) False Nothing False (textMsg itemText :| []))
            case r of
              Right _ -> incr approvals >>= \c -> logL env ["APPROVE", tshow c, itemText]
              Left e -> logErr env "approve" e
      _ -> pure ()
    e -> commonEvent env e
  statsLoop env [("approvals", approvals)]
  let User {userId} = nFirst n
  dirLink <- waitReadFile (arg env "dirlink")
  asUserStr n userId ("/c " <> trim dirLink) >>= either (logErr env "connect") (\_ -> logL env ["CONNECTING"])
  ctId <- takeTimeout 300 ctV >>= maybe (die "admin not connected") pure
  logL env ["ADMIN-CONNECTED", tshow ctId]
  writeFileAtomic (out env </> "admin-connected") (show ctId)
  waitFile (out env </> "stop")
  flushAndExit env

trim :: String -> String
trim = T.unpack . T.strip . T.pack

type OwnerWaits = TVar (M.Map (Int, UserId) (TMVar Int64, TMVar Text))

-- group owners: connect to the directory, create a group, invite the directory as admin, wait for the link
dirOwners :: Env -> IO ()
dirOwners env = do
  waits <- newTVarIO M.empty :: IO OwnerWaits
  received <- newTVarIO 0
  registered <- newTVarIO 0
  linksLock <- newMVar ()
  let withWait n uid f = atomically $ readTVar waits >>= mapM_ f . M.lookup (nIx n, uid)
      handler n = \case
        CEvtContactConnected {user = User {userId}, contact = Contact {contactId}} ->
          withWait n userId $ \(cv, _) -> void $ tryPutTMVar cv contactId
        CEvtNewChatItems {user = User {userId}, chatItems} -> forM_ chatItems $ \ci -> case ci of
          AChatItem SCTDirect SMDRcv (DirectChat _) ChatItem {meta = CIMeta {itemText}}
            | "Link to join the group " `T.isPrefixOf` itemText -> withWait n userId $ \(_, lv) -> void $ tryPutTMVar lv (last $ T.words itemText)
          _ -> receipt env n userId received ci
        e -> commonEvent env e
  nodes <- forConcurrently [1 .. argI env "nodes" 1] $ \i -> do
    let name = "o" <> show i
    n <- startNode env i name handler
    us <- createUsers env n name (argI env "users" 1)
    pure (n, us)
  let owners = zip [1 :: Int ..] [(n, u) | (n, us) <- nodes, u <- us]
  logL env ["OWNERS", tshow (length owners)]
  statsLoop env [("registered", registered), ("received", received)]
  dirLink <- trim <$> waitReadFile (arg env "dirlink")
  limiter <- newLimiter (read $ arg env "rate")
  forConcurrently_ owners $ \(ix, (n, User {userId})) -> do
    cv <- newEmptyTMVarIO
    lv <- newEmptyTMVarIO
    atomically $ modifyTVar' waits $ M.insert (nIx n, userId) (cv, lv)
    limiter
    t0 <- nowMs
    asUserStr n userId ("/c " <> dirLink) >>= either (logErr env "ownerConnect") (const $ pure ())
    takeTimeout 600 cv >>= \case
      Nothing -> logErr env "ownerConnectTimeout" ix
      Just ctId -> do
        t1 <- nowMs
        asUserStr n userId ("/g g" <> show ix) >>= \case
          Right (CRGroupCreated _ GroupInfo {groupId}) ->
            asUser n userId (APIAddMember groupId ctId GRAdmin) >>= \case
              Right CRSentGroupInvitation {} ->
                takeTimeout (argI env "regtimeout" 1800) lv >>= \case
                  Just link -> do
                    t2 <- nowMs
                    c <- incr registered
                    logAt env t2 ["REG", tshow ix, tshow (nIx n), tshow userId, tshow groupId, tshow (t1 - t0), tshow (t2 - t0), tshow c]
                    withMVar linksLock $ \_ -> appendFile (out env </> "links") (show ix <> " " <> T.unpack link <> "\n")
                  Nothing -> logErr env "ownerLinkTimeout" ix
              r -> logErr env "addMember" r
          r -> logErr env "newGroup" r
  c <- readTVarIO registered
  logL env ["OWNERS-DONE", tshow c, tshow (length owners)]
  writeFileAtomic (out env </> "owners-done") (show c)
  waitFile (out env </> "stop")
  flushAndExit env

-- group members: join through the directory's links, pass the captcha, then post messages
dirMembers :: Env -> IO ()
dirMembers env = do
  let shard = arg env "shard"
      shardIx = argI env "shardix" 0
  joined <- newTVarIO 0
  started <- newTVarIO 0
  received <- newTVarIO 0
  sent <- newTVarIO 0
  captchas <- newTVarIO 0
  joinedGroups <- newTVarIO (M.empty :: M.Map (Int, UserId) Int64)
  seqV <- newTVarIO (0 :: Int)
  let sendMsg n uid gId = do
        s <- atomically $ stateTVar seqV $ \c -> (c + 1, c + 1)
        ts <- nowMs
        let k = "m" <> T.pack shard <> "." <> tshow (nIx n) <> "." <> tshow uid <> "." <> tshow s
        r <- asUser n uid (APISendMessages (SRGroup gId Nothing False) False Nothing False (textMsg (k <> ":" <> tshow ts) :| []))
        either (logErr env "send") (\_ -> incr sent >> logAt env ts ["S", k, tshow gId]) r
      handler n = \case
        CEvtUserJoinedGroup {user = User {userId}, groupInfo = GroupInfo {groupId, membership}}
          | joinedNow membership -> do
              void $ incr joined
              atomically $ modifyTVar' joinedGroups $ M.insert (nIx n, userId) groupId
              logL env ["JD", tshow (nIx n), tshow userId, tshow groupId]
              enqueue n $ sendMsg n userId groupId
        CEvtNewChatItems {user = User {userId}, chatItems} -> forM_ chatItems $ \ci -> case ci of
          AChatItem SCTGroup SMDRcv (GroupChat GroupInfo {groupId} (Just _)) ChatItem {meta = CIMeta {itemText}}
            | T.length itemText == 7 && T.all (\c -> isAscii c && isAlphaNum c) itemText -> do
                void $ incr captchas
                enqueue n $
                  asUser n userId (APISendMessages (SRGroup groupId (Just (GCSMemberSupport Nothing)) False) False Nothing False (textMsg itemText :| []))
                    >>= either (logErr env "captcha") (\_ -> logL env ["CAPTCHA", tshow (nIx n), tshow userId, tshow groupId])
          _ -> receipt env n userId received ci
        e -> commonEvent env e
  waitFile (out env </> "owners-done")
  links <- map (\l -> case words l of [_, lnk] -> lnk; _ -> error ("bad link line " <> l)) . lines <$> readFile (out env </> "links")
  when (null links) $ die "no group links"
  nodes <- forConcurrently [1 .. argI env "nodes" 1] $ \i -> do
    let name = "m" <> shard <> "n" <> show i
    n <- startNode env i name handler
    us <- createUsers env n name (argI env "users" 1)
    pure (n, us)
  let usersPerNode = argI env "users" 1
      nodeMembers = [(n, zip [shardIx + (nIx n - 1) * usersPerNode ..] us) | (n, us) <- nodes]
      total = sum $ map (length . snd) nodes
      nLinks = length links
  logL env ["MEMBERS", tshow total, "groups", tshow nLinks]
  writeFileAtomic (out env </> ("ready-" <> shard)) (show total)
  statsLoop env [("started", started), ("joined", joined), ("captchas", captchas), ("sent", sent), ("received", received)]
  waitFile (out env </> "joins-go")
  limiter <- newLimiter (read $ arg env "rate")
  forConcurrently_ nodeMembers $ \(n, ius) -> forM_ ius $ \(ix, User {userId}) -> do
    let g = ix `mod` nLinks
    limiter
    void $ incr started
    t0 <- nowMs
    asUserStr n userId ("/c " <> links !! g) >>= \case
      Right _ -> nowMs >>= \t1 -> logAt env t1 ["JS", tshow (nIx n), tshow userId, tshow g, tshow (t1 - t0)]
      Left e -> logErr env "memberConnect" e
  void $ waitUntil (argI env "jointimeout" 900) $ (>= total) <$> readTVarIO joined
  j <- readTVarIO joined
  logL env ["JOINED-ALL", tshow j, tshow total]
  writeFileAtomic (out env </> ("joined-" <> shard)) (show j <> " " <> show total)
  let period = argI env "msgperiod" 0
      duration = argI env "msgduration" 0
  when (period > 0 && duration > 0) $ do
    waitFile (out env </> "msgs-go")
    logL env ["MSGS-GO"]
    tEnd <- (+ fromIntegral duration * 1000) <$> nowMs
    forConcurrently_ nodes $ \(n, _) -> do
      gs <- M.toList . M.filterWithKey (\(i, _) _ -> i == nIx n) <$> readTVarIO joinedGroups
      unless (null gs) $ do
        let gap = (period * 1000000) `div` length gs
            loop = do
              t <- nowMs
              when (t < tEnd) $ do
                forM_ gs $ \((_, uid), gId) -> do
                  t' <- nowMs
                  when (t' < tEnd) $ sendMsg n uid gId >> threadDelay gap
                loop
        loop
    logL env ["MSGS-DONE"]
  writeFileAtomic (out env </> ("done-" <> shard)) ""
  waitFile (out env </> "stop")
  flushAndExit env
