{-# LANGUAGE CApiFFI #-}
{-# LANGUAGE LambdaCase #-}

module Simplex.Chat.Model.Types where

import Data.ByteString (ByteString)
import Data.Int (Int64)
import Data.Text (Text)
import Data.Word (Word16, Word32, Word8)
import Simplex.Messaging.Agent.Client (SMPServerSubs (..))

data SubsTotal = SubsTotal
  { subs :: SMPServerSubs,
    hasSession :: Bool
  }
  deriving (Eq, Show)

data RootType = RTSubsTotal | RTWidget
  deriving (Eq, Show, Enum, Bounded)

rootTypeId :: RootType -> Word32
rootTypeId = \case
  RTSubsTotal -> typeSubsTotal
  RTWidget -> typeWidget

data ModelWrite
  = MWPut Word32 Int64 ByteString
  | MWDelete Word32 Int64

data View = View
  { viewNode :: Word32,
    viewContent :: ViewContent,
    viewStyles :: [ViewStyle],
    viewPaint :: Maybe ViewPaint,
    viewAction :: Maybe ViewAction
  }

data ViewContent = VCBox [View] | VCText Text

data ViewStyle = ViewStyle
  { styleProp :: Word16,
    styleEdge :: Word8,
    styleUnit :: Word8,
    styleValue :: Float
  }

data ViewPaint = ViewPaint
  { paintBackground :: Word16,
    paintRadius :: Float
  }

data ViewAction = ViewAction
  { actionTap :: Word32,
    actionLabel :: Text
  }

data ModelEvent = METap {eventNode :: Word32, eventAction :: Word32}
  deriving (Eq, Show)

foreign import capi "chat_model.h value CHAT_MODEL_TYPE_SUBS_TOTAL" typeSubsTotal :: Word32

foreign import capi "chat_model.h value CHAT_MODEL_TYPE_WIDGET" typeWidget :: Word32

foreign import capi "chat_model.h value CHAT_MODEL_TYPE_COUNT" rootTypeCount :: Word32

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_EV_TAP" viewEventTap :: Word32

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_KIND_BOX" viewKindBox :: Word16

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_KIND_TEXT" viewKindText :: Word16

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_ROLE_BUTTON" viewRoleButton :: Word16

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_S_DIRECTION" styleDirection :: Word16

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_S_ALIGN_SELF" styleAlignSelf :: Word16

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_S_WIDTH" styleWidth :: Word16

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_S_HEIGHT" styleHeight :: Word16

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_S_PADDING" stylePadding :: Word16

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_S_GAP" styleGap :: Word16

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_S_TEXT_ROLE" styleTextRole :: Word16

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_U_POINTS" unitPoints :: Word8

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_U_ENUM" unitEnum :: Word8

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_E_ALL" edgeAll :: Word8

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_E_HORIZONTAL" edgeHorizontal :: Word8

foreign import capi "chat_model.h value CHAT_MODEL_VIEW_E_VERTICAL" edgeVertical :: Word8
