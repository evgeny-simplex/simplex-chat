{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

module Simplex.Chat.Mobile.Bench
  ( cChatBenchMasterResizeImage,
    cChatBenchMasterResizeImageUri,
    cChatBenchMasterResizeImageFile,
    cChatBenchMasterResizeImageFileUri,
  )
where

import Codec.Picture (DynamicImage)
import Control.Monad.Except (ExceptT (..), runExceptT)
import Data.ByteString (ByteString)
import qualified Data.ByteString as B
import qualified Data.ByteString.Base64.Lazy as LB64
import qualified Data.ByteString.Lazy as LB
import Data.Word (Word8)
import Foreign.C (CInt (..), CString, peekCString)
import Foreign.Ptr (Ptr)
import Simplex.Chat.Image (ColourProfile, ImageFormat (..), decodeResizable, imageFormat, maxDecodeMemoryMB, resizeImage, resizeImageDataUri)
import Simplex.Chat.Mobile.Shared (getByteString, newCStringFromLazyBS)
import Simplex.Messaging.Util (catchAll)
import UnliftIO (Handle, IOMode (..), hFileSize, tryIO, withBinaryFile)

foreign export ccall "chat_bench_master_resize_image" cChatBenchMasterResizeImage :: Ptr Word8 -> CInt -> CInt -> CInt -> IO CString

foreign export ccall "chat_bench_master_resize_image_uri" cChatBenchMasterResizeImageUri :: Ptr Word8 -> CInt -> CInt -> IO CString

foreign export ccall "chat_bench_master_resize_image_file" cChatBenchMasterResizeImageFile :: CString -> CInt -> CInt -> IO CString

foreign export ccall "chat_bench_master_resize_image_file_uri" cChatBenchMasterResizeImageFileUri :: CString -> CInt -> IO CString

cChatBenchMasterResizeImageUri :: Ptr Word8 -> CInt -> CInt -> IO CString
cChatBenchMasterResizeImageUri ptr len = cResizeImageUri $ getByteString ptr len

cChatBenchMasterResizeImage :: Ptr Word8 -> CInt -> CInt -> CInt -> IO CString
cChatBenchMasterResizeImage ptr len = cResizeImageData $ getByteString ptr len

cChatBenchMasterResizeImageFileUri :: CString -> CInt -> IO CString
cChatBenchMasterResizeImageFileUri = cResizeImageUri . readFilePath

cChatBenchMasterResizeImageFile :: CString -> CInt -> CInt -> IO CString
cChatBenchMasterResizeImageFile = cResizeImageData . readFilePath

readFilePath :: CString -> IO ByteString
readFilePath cPath = do
  path <- peekCString cPath
  withBinaryFile path ReadMode hGetImage

hGetImage :: Handle -> IO ByteString
hGetImage h =
  tryIO (hFileSize h) >>= \case
    Right size
      | size > fromIntegral maxSize -> tooLarge
      | otherwise -> B.hGet h $ fromIntegral size
    Left _ -> do
      s <- LB.hGet h $ maxSize + 1
      if LB.length s > fromIntegral maxSize then tooLarge else pure $ LB.toStrict s
  where
    maxSize = maxDecodeMemoryMB * 1048576
    tooLarge = fail "image file is too large"

cResizeImageUri :: IO ByteString -> CInt -> IO CString
cResizeImageUri input maxSize = cResizeImage id (resizeImageDataUri $ fromIntegral maxSize) input

cResizeImageData :: IO ByteString -> CInt -> CInt -> IO CString
cResizeImageData input maxSize png = cResizeImage LB64.encode resize input
  where
    resize img = resizeImage (format img) (fromIntegral maxSize) img
    format img = case compare png 0 of
      LT -> imageFormat img
      EQ -> IFJpeg
      GT -> IFPng

cResizeImage :: (LB.ByteString -> LB.ByteString) -> (DynamicImage -> ColourProfile -> IO (Either String LB.ByteString)) -> IO ByteString -> IO CString
cResizeImage encode resize input = do
  r <- runCatchExceptT $ ExceptT . uncurry resize =<< ExceptT (decodeResizable =<< input)
  newCStringFromLazyBS $ either (const "") encode r

runCatchExceptT :: ExceptT String IO a -> IO (Either String a)
runCatchExceptT action = runExceptT action `catchAll` (pure . Left . show)
