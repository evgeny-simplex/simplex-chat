{-# LANGUAGE MagicHash #-}
{-# LANGUAGE UnboxedTuples #-}

import Data.List (dropWhileEnd)
import Foreign
import Foreign.C.String (withCString)
import GHC.Exts (Int (I#), MutableByteArray#, RealWorld, getSizeofMutableByteArray#)
import GHC.ForeignPtr (ForeignPtr (..), ForeignPtrContents (..))
import GHC.IO (IO (..))
import System.Directory.Internal (WhetherFollow (..), c_AT_FDCWD, c_fstatat, getMetadataAt, os)
import qualified System.Posix.Files as Posix
import System.Posix.Internals (sizeof_stat)

main :: IO ()
main = do
  Posix.FileStatus directoryStat <- getMetadataAt NoFollow Nothing (os "/")
  Posix.FileStatus unixStat <- Posix.getSymbolicLinkStatus "/"
  putStrLn . ("directory getMetadataAt buffer: " <>) . show =<< allocated directoryStat
  putStrLn . ("directory c_fstatat writes: " <>) . show =<< written
  putStrLn . ("unix getSymbolicLinkStatus buffer: " <>) . show =<< allocated unixStat
  putStrLn $ "base sizeof_stat: " <> show sizeof_stat

allocated :: ForeignPtr a -> IO (Maybe Int)
allocated (ForeignPtr _ contents) = case contents of
  MallocPtr mba _ -> Just <$> byteSize mba
  PlainPtr mba -> Just <$> byteSize mba
  _ -> pure Nothing

byteSize :: MutableByteArray# RealWorld -> IO Int
byteSize mba = IO $ \s -> case getSizeofMutableByteArray# mba s of (# s', n #) -> (# s', I# n #)

written :: IO Int
written = allocaBytes size $ \buf -> do
  fillBytes buf 0xAA size
  _ <- withCString "/" $ \path -> c_fstatat c_AT_FDCWD path (castPtr buf) 0
  length . dropWhileEnd (== 0xAA) <$> peekArray size (buf :: Ptr Word8)
  where
    size = 256
