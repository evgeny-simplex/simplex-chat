{-# LANGUAGE CApiFFI #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TemplateHaskell #-}

module Simplex.Chat.Model where

import Control.Concurrent (threadDelay)
import Control.Concurrent.MVar (MVar, newEmptyMVar, takeMVar)
import Control.Concurrent.STM (retry)
import Control.Logger.Simple (logError)
import Control.Monad (foldM_, forM_, when, zipWithM_)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Reader (ask)
import qualified Data.ByteString as B
import qualified Data.ByteString.Unsafe as BU
import Data.Functor (($>))
import Data.Int (Int64)
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as M
import Data.Maybe (catMaybes, isJust)
import Data.Text (Text)
import Data.Text.Encoding (encodeUtf8)
import Data.Word (Word16, Word32, Word64, Word8)
import Foreign.C.String (CString)
import Foreign.C.Types (CInt (..))
import Foreign.Marshal.Alloc (allocaBytes, allocaBytesAligned)
import Foreign.Marshal.Utils (copyBytes)
import Foreign.Ptr (Ptr, castPtr, plusPtr)
import Foreign.StablePtr (castStablePtrToPtr, freeStablePtr)
import Foreign.Storable (Storable (..))
import GHC.Conc (newStablePtrPrimMVar)
import Language.Haskell.TH.Syntax (ForeignSrcLang (LangC), addDependentFile, addForeignFilePath)
import Simplex.Chat.Controller (CM', ChatController (..), ModelWriters (..))
import Simplex.Chat.Model.Types
import Simplex.Chat.Types (User (..), aUserId)
import Simplex.Messaging.Agent.Client (AgentClient, SMPServerSubs (..), getAgentSubsTotal)
import Simplex.Messaging.Agent.Protocol (UserId)
import Simplex.Messaging.Util (tshow)
import UnliftIO.Async (async, uninterruptibleCancel)
import qualified UnliftIO.Exception as E
import UnliftIO.STM

$( do
     addForeignFilePath LangC "src/Simplex/Chat/Model/chat_model.c"
     mapM_ addDependentFile ["src/Simplex/Chat/Model/chat_model.c", "src/Simplex/Chat/Model/chat_model.h"]
     pure []
 )

data ModelWriter = SubsTotalWriter | WidgetWriter
  deriving (Eq, Show, Enum, Bounded)

startModel :: CM' ()
startModel = do
  ChatController {modelWriters} <- ask
  E.mask $ \restore ->
    readTVarIO modelWriters >>= \case
      Just _ -> pure ()
      Nothing ->
        liftIO (c_chat_model_open rootTypeCount) >>= \case
          0 -> do
            ws <- mapM (async . restore . runModelWriter) [minBound .. maxBound]
            atomically $ writeTVar modelWriters $ Just $ ModelWriters ws
          -1 -> logError "chat model is open by another controller"
          r -> logError ("chat model has another count of types: " <> tshow r)

stopModel :: ChatController -> IO ()
stopModel ChatController {modelWriters} =
  atomically (swapTVar modelWriters Nothing) >>= mapM_ (\(ModelWriters ws) -> mapM_ uninterruptibleCancel ws >> c_chat_model_close)

runModelWriter :: ModelWriter -> CM' ()
runModelWriter = \case
  SubsTotalWriter -> do
    ChatController {smpAgent, currentUser, usersHidden} <- ask
    let write last_ = do
          t <- atomically $ do
            activeId <- fmap aUserId <$> readTVar currentUser
            totals <- currentSubsTotal smpAgent usersHidden activeId
            if Just totals == last_ then retry else pure totals
          writeSubsTotal 0 t
          threadDelay 100000
          write (Just t)
    liftIO $ write Nothing `E.catch` (\(e :: E.SomeException) -> logError $ "model writer stopped: " <> tshow e)
  WidgetWriter ->
    liftIO $ runWidgetWriter 0 `E.catch` (\(e :: E.SomeException) -> logError $ "model writer stopped: " <> tshow e)

runWidgetWriter :: Int -> IO ()
runWidgetWriter taps = do
  putView typeWidget 0 $ widgetView taps
  es <- takeModelEvents typeWidget
  runWidgetWriter $ taps + length [() | METap {eventAction = 1} <- es]

widgetView :: Int -> View
widgetView taps =
  View 1 (VCBox [title, count, marks, button]) [column, padding 12, gap 8] (Just $ ViewPaint 1 12) Nothing
  where
    title = textView 2 1 "Widget from the core"
    count = textView 3 0 $ "Tapped " <> tshow taps <> " times"
    marks = View 4 (VCBox [mark i | i <- [1 .. fromIntegral (taps `mod` 11)]]) [row, gap 4, points styleHeight 8] Nothing Nothing
    mark i = View (100 + i) (VCBox []) [points styleWidth 12, points styleHeight 8] (Just $ ViewPaint 2 2) Nothing
    button = View 5 (VCBox [textView 6 2 "Tap"]) [row, enum styleAlignSelf 2, edged edgeVertical 8, edged edgeHorizontal 16] (Just $ ViewPaint 2 8) (Just $ ViewAction 1 "Tap the widget")
    textView n role s = View n (VCText s) [enum styleTextRole role] Nothing Nothing
    column = enum styleDirection 0
    row = enum styleDirection 1
    padding = edged edgeAll
    gap = points styleGap
    enum p = ViewStyle p edgeAll unitEnum
    points p = ViewStyle p edgeAll unitPoints
    edged e = ViewStyle stylePadding e unitPoints

putView :: Word32 -> Int64 -> View -> IO ()
putView t eid v = do
  checkResult "chat_model_view_begin" =<< c_chat_model_view_begin t
  addView 0 0 v
  tryPut 1000
  where
    addView :: Word32 -> Word64 -> View -> IO ()
    addView parent key View {viewNode, viewContent, viewStyles, viewPaint, viewAction} = do
      checkResult "chat_model_view_node" =<< c_chat_model_view_node t viewNode (contentKind viewContent) parent key
      forM_ viewStyles $ \ViewStyle {styleProp, styleEdge, styleUnit, styleValue} ->
        checkResult "chat_model_view_style" =<< c_chat_model_view_style t viewNode styleProp styleEdge styleUnit styleValue
      forM_ viewPaint $ \ViewPaint {paintBackground, paintRadius} ->
        checkResult "chat_model_view_paint" =<< c_chat_model_view_paint t viewNode paintBackground 0 paintRadius 1
      forM_ viewAction $ \ViewAction {actionTap, actionLabel} -> do
        checkResult "chat_model_view_input" =<< c_chat_model_view_input t viewNode actionTap 0
        withUtf8 actionLabel $ \s n -> checkResult "chat_model_view_a11y" =<< c_chat_model_view_a11y t viewNode viewRoleButton 0 s n
      case viewContent of
        VCText s -> withUtf8 s $ \p n -> checkResult "chat_model_view_text" =<< c_chat_model_view_text t viewNode p n
        VCBox vs -> zipWithM_ (addView viewNode) [0 ..] vs
    contentKind = \case
      VCBox _ -> viewKindBox
      VCText _ -> viewKindText
    tryPut pause =
      c_chat_model_view_put t eid >>= \case
        0 -> threadDelay pause >> tryPut (min 16000 $ 2 * pause)
        r -> checkResult "chat_model_view_put" r
    withUtf8 :: Text -> (CString -> Word32 -> IO ()) -> IO ()
    withUtf8 s f = B.useAsCStringLen (encodeUtf8 s) $ \(p, n) -> f p (fromIntegral n)

takeModelEvents :: Word32 -> IO [ModelEvent]
takeModelEvents t = allocaBytes (24 * capacity) loop
  where
    capacity = 64
    loop buf = do
      mv <- newEmptyMVar :: IO (MVar ())
      sp <- newStablePtrPrimMVar mv
      n <- c_chat_model_events_take t buf (fromIntegral capacity) (castStablePtrToPtr sp)
      if n == 0
        then takeMVar mv >> loop buf
        else do
          freeStablePtr sp
          checkResult "chat_model_events_take" n
          catMaybes <$> mapM (peekEvent buf) [0 .. fromIntegral n - 1]
    peekEvent :: Ptr Word8 -> Int -> IO (Maybe ModelEvent)
    peekEvent buf i = do
      let p = buf `plusPtr` (24 * i)
      op <- peekByteOff p 4
      if op == viewEventTap
        then Just <$> (METap <$> peekByteOff p 16 <*> peekByteOff p 20)
        else pure Nothing

checkResult :: String -> CInt -> IO ()
checkResult f r = when (r < 0) $ E.throwIO $ userError $ f <> " returned " <> show r

writeSubsTotal :: Int64 -> SubsTotal -> IO ()
writeSubsTotal eid SubsTotal {subs = SMPServerSubs {ssActive, ssPending}, hasSession} = tryPut 1000
  where
    tryPut pause = do
      r <- c_chat_model_put_subs_total eid (fromIntegral ssActive) (fromIntegral ssPending) (if hasSession then 1 else 0)
      when (r < 0) $ E.throwIO $ userError $ "chat_model_put_subs_total returned " <> show r
      when (r == 0) $ threadDelay pause >> tryPut (min 16000 $ 2 * pause)

currentSubsTotal :: AgentClient -> TVar (Map UserId Bool) -> Maybe UserId -> STM SubsTotal
currentSubsTotal a hiddenVar activeId = do
  hidden <- readTVar hiddenVar
  uncurry SubsTotal <$> getAgentSubsTotal a (countedUserIds activeId hidden)

countedUserIds :: Maybe UserId -> Map UserId Bool -> [UserId]
countedUserIds activeId hidden = maybe id (:) activeId [uId | (uId, False) <- M.assocs hidden, Just uId /= activeId]

hiddenEntry :: User -> (UserId, Bool)
hiddenEntry u@User {viewPwdHash} = (aUserId u, isJust viewPwdHash)

applyWrites :: [ModelWrite] -> IO Int
applyWrites ws =
  allocaBytesAligned (24 * length ws) 8 $ \wp ->
    allocaBytesAligned (max 16 $ sum [B.length b | MWPut _ _ b <- ws]) 16 $ \bp -> do
      foldM_ (pokeWrite wp bp) 0 (zip [0 ..] ws)
      r <- c_chat_model_apply wp (fromIntegral $ length ws) bp
      when (r < 0) $ E.throwIO $ userError $ "chat_model_apply returned " <> show r
      pure $ fromIntegral r
  where
    pokeWrite :: Ptr Word8 -> Ptr Word8 -> Int -> (Int, ModelWrite) -> IO Int
    pokeWrite wp bp off (i, w) = case w of
      MWPut t eid b -> do
        pokeEntry t 1 eid off (B.length b)
        BU.unsafeUseAsCString b $ \s -> copyBytes (bp `plusPtr` off) (castPtr s) (B.length b)
        pure $ off + B.length b
      MWDelete t eid -> pokeEntry t 2 eid 0 0 $> off
      where
        pokeEntry :: Word32 -> Word32 -> Int64 -> Int -> Int -> IO ()
        pokeEntry t op eid o n = do
          let p = wp `plusPtr` (24 * i) :: Ptr Word8
          pokeByteOff p 0 t
          pokeByteOff p 4 op
          pokeByteOff p 8 eid
          pokeByteOff p 16 (fromIntegral o :: Word32)
          pokeByteOff p 20 (fromIntegral n :: Word32)

foreign import ccall unsafe "chat_model_open" c_chat_model_open :: Word32 -> IO CInt

foreign import ccall unsafe "chat_model_close" c_chat_model_close :: IO ()

foreign import ccall safe "chat_model_apply" c_chat_model_apply :: Ptr Word8 -> Word32 -> Ptr Word8 -> IO CInt

foreign import capi safe "chat_model.h chat_model_put_subs_total" c_chat_model_put_subs_total :: Int64 -> Int64 -> Int64 -> CInt -> IO CInt

foreign import capi unsafe "chat_model.h chat_model_view_begin" c_chat_model_view_begin :: Word32 -> IO CInt

foreign import capi unsafe "chat_model.h chat_model_view_node" c_chat_model_view_node :: Word32 -> Word32 -> Word16 -> Word32 -> Word64 -> IO CInt

foreign import capi unsafe "chat_model.h chat_model_view_style" c_chat_model_view_style :: Word32 -> Word32 -> Word16 -> Word8 -> Word8 -> Float -> IO CInt

foreign import capi unsafe "chat_model.h chat_model_view_paint" c_chat_model_view_paint :: Word32 -> Word32 -> Word16 -> Word16 -> Float -> Float -> IO CInt

foreign import capi unsafe "chat_model.h chat_model_view_text" c_chat_model_view_text :: Word32 -> Word32 -> CString -> Word32 -> IO CInt

foreign import capi unsafe "chat_model.h chat_model_view_a11y" c_chat_model_view_a11y :: Word32 -> Word32 -> Word16 -> Word16 -> CString -> Word32 -> IO CInt

foreign import capi unsafe "chat_model.h chat_model_view_input" c_chat_model_view_input :: Word32 -> Word32 -> Word32 -> Word32 -> IO CInt

foreign import capi safe "chat_model.h chat_model_view_put" c_chat_model_view_put :: Word32 -> Int64 -> IO CInt

foreign import capi unsafe "chat_model.h chat_model_events_take" c_chat_model_events_take :: Word32 -> Ptr Word8 -> CInt -> Ptr () -> IO CInt
