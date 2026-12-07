{-# LANGUAGE OverloadedStrings #-}

module MediaTests where

import Codec.Picture.Sandbox (Codec (..), Container (..), Media (..), Rotation (..), Track (..), VideoShape (..))
import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.Text.Encoding (decodeLatin1)
import Simplex.Chat.Messages (FileMedia (..), storedFileMedia, videoFileMedia, voiceFileMedia)
import Simplex.Messaging.Encoding.String (strEncode)
import Test.Hspec

mediaTests :: Spec
mediaTests = do
  it "plays a video of one video track and sound tracks of the listed codecs" $ do
    forM_ ["avc1", "avc3", "hvc1", "hev1", "vp08", "vp09", "av01"] $ \codec ->
      videoFileMedia (mp4 [video codec Rotation0]) `shouldBe` FMVideo 320 240 (Just 2)
    forM_ ["mp4a.40.2", "mp4a.40.5", "mp4a.40.29", "mp4a.67", "mp4a.69", "mp4a.6B", ".mp3", "Opus"] $ \codec ->
      videoFileMedia (mp4 [video "avc1" Rotation0, audio codec]) `shouldBe` FMVideo 320 240 (Just 2)
    forM_ ["V_MPEG4/ISO/AVC", "V_MPEGH/ISO/HEVC", "V_VP8", "V_VP9", "V_AV1"] $ \codec ->
      videoFileMedia (mkv [video codec Rotation0]) `shouldBe` FMVideo 320 240 (Just 2)
    forM_ ["A_AAC.2", "A_AAC.5", "A_AAC.29", "A_OPUS", "A_VORBIS", "A_MPEG/L3"] $ \codec ->
      videoFileMedia (mkv [video "V_VP9" Rotation0, audio codec]) `shouldBe` FMVideo 320 240 (Just 2)
    videoFileMedia (mp4 [audio "mp4a.40.2", video "avc1" Rotation0, audio "Opus"]) `shouldBe` FMVideo 320 240 (Just 2)
  it "swaps the sides of a video turned by a quarter" $ do
    videoFileMedia (mp4 [video "avc1" Rotation90]) `shouldBe` FMVideo 240 320 (Just 2)
    videoFileMedia (mp4 [video "avc1" Rotation270]) `shouldBe` FMVideo 240 320 (Just 2)
    videoFileMedia (mp4 [video "avc1" Rotation180]) `shouldBe` FMVideo 320 240 (Just 2)
  it "gives a video without a stated duration none" $
    videoFileMedia (Media MP4 Nothing [video "avc1" Rotation0]) `shouldBe` FMVideo 320 240 Nothing
  it "shows any other video as a file" $ do
    videoFileMedia (mp4 [video "mp4v" Rotation0]) `shouldBe` FMFile
    videoFileMedia (mp4 [video "V_VP9" Rotation0]) `shouldBe` FMFile
    videoFileMedia (mkv [video "avc1" Rotation0]) `shouldBe` FMFile
    videoFileMedia (mp4 [video "avc1" Rotation0, audio "ac-3"]) `shouldBe` FMFile
    videoFileMedia (mp4 [video "avc1" Rotation0, audio "mp4a.40.2", audio "ac-3"]) `shouldBe` FMFile
    videoFileMedia (mp4 [video "avc1" Rotation0, audio "mp4a.40.42"]) `shouldBe` FMFile
    videoFileMedia (mkv [video "V_VP9" Rotation0, audio "A_AC3"]) `shouldBe` FMFile
    forM_ ["A_AAC", "A_AAC.1", "A_AAC.42", "A_AAC/MPEG4/LC", "A_MPEG/L2", "mp4a.40.2"] $ \codec ->
      videoFileMedia (mkv [video "V_VP9" Rotation0, audio codec]) `shouldBe` FMFile
    videoFileMedia (mp4 [video "avc1" Rotation0, video "avc1" Rotation0]) `shouldBe` FMFile
    videoFileMedia (mp4 [video "avc1" Rotation0, video "mp4v" Rotation0]) `shouldBe` FMFile
    videoFileMedia (mp4 [video "avc1" Rotation0, TextTrack (Codec "tx3g")]) `shouldBe` FMFile
    videoFileMedia (mkv [video "V_VP9" Rotation0, TextTrack (Codec "S_TEXT/UTF8")]) `shouldBe` FMFile
    videoFileMedia (mp4 [audio "mp4a.40.2"]) `shouldBe` FMFile
    videoFileMedia (mp4 []) `shouldBe` FMFile
  it "plays a voice message of one AAC track in MP4" $ do
    forM_ ["mp4a.40.2", "mp4a.40.5", "mp4a.40.29"] $ \codec ->
      voiceFileMedia (mp4 [audio codec]) `shouldBe` FMVoice (Just 2)
    voiceFileMedia (Media MP4 Nothing [audio "mp4a.40.2"]) `shouldBe` FMVoice Nothing
  it "shows any other voice message as a file" $ do
    voiceFileMedia (mp4 [audio "Opus"]) `shouldBe` FMFile
    voiceFileMedia (mp4 [audio "mp4a.6B"]) `shouldBe` FMFile
    voiceFileMedia (mp4 [audio "mp4a.40"]) `shouldBe` FMFile
    voiceFileMedia (mkv [audio "A_AAC"]) `shouldBe` FMFile
    voiceFileMedia (mkv [audio "A_AAC.2"]) `shouldBe` FMFile
    voiceFileMedia (mp4 [audio "mp4a.40.2", audio "mp4a.40.2"]) `shouldBe` FMFile
    voiceFileMedia (mp4 [video "avc1" Rotation0, audio "mp4a.40.2"]) `shouldBe` FMFile
    voiceFileMedia (mp4 [audio "mp4a.40.2", TextTrack (Codec "tx3g")]) `shouldBe` FMFile
    voiceFileMedia (mp4 []) `shouldBe` FMFile
  it "reads the stored media back, and a stored value it cannot read as absent" $ do
    forM_ [FMVideo 320 240 (Just 2), FMVideo 240 320 Nothing, FMVoice (Just 9), FMVoice Nothing, FMFile] $ \media ->
      storedFileMedia (decodeLatin1 $ strEncode media) `shouldBe` Just media
    storedFileMedia "stream 1 2" `shouldBe` Nothing
    storedFileMedia "video 320" `shouldBe` Nothing
  where
    mp4 = Media MP4 (Just 2000)
    mkv = Media Matroska (Just 2000)
    video :: ByteString -> Rotation -> Track
    video codec = VideoTrack (Codec codec) . VideoShape 320 240
    audio :: ByteString -> Track
    audio = AudioTrack . Codec
