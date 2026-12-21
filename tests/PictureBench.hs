{-# LANGUAGE BlockArguments #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}

module Main where

import Codec.Picture (DynamicImage, Image (..), Pixel8, PixelRGB8 (..), PixelRGBA16 (..), PixelRGBA8 (..), generateImage)
import Codec.Picture.Gif (GifDisposalMethod (..), GifEncode (..), GifFrame (..), GifLooping (..), encodeComplexGifImage, encodeGifImage, greyPalette)
import Codec.Picture.JPEGTurbo (encodeRGB)
import Codec.Picture.Jpg (encodeJpegAtQuality)
import Codec.Picture.Png (encodePng)
import Codec.Picture.Types (convertImage)
import qualified Codec.Compression.Zlib as Z
import Control.Exception (IOException, try)
import Control.Monad (forM, forM_, replicateM, replicateM_, unless, when)
import Control.Monad.Except (ExceptT (..), runExceptT)
import Control.Monad.IO.Class (liftIO)
import Data.Bits (complement, shiftR, xor, (.&.))
import qualified Data.ByteString as B
import qualified Data.ByteString.Base64 as B64
import qualified Data.ByteString.Base64.Lazy as LB64
import qualified Data.ByteString.Builder as BB
import qualified Data.ByteString.Char8 as B8
import qualified Data.ByteString.Lazy as LB
import Data.List (intercalate, sort, sortOn)
import Data.Maybe (fromMaybe)
import qualified Data.Vector.Storable as VS
import qualified Data.Vector.Storable.Mutable as VSM
import Foreign (Ptr, Word32, Word64, Word8, allocaArray, allocaBytes, castPtr, finalizeForeignPtr, free, nullPtr, peekArray, peekByteOff, with, withForeignPtr)
import Foreign.C (CInt (..), CLong, CSize (..), withCString)
import GHC.Clock (getMonotonicTime)
import Simplex.Chat.Image (ColourProfile, decodeResizable, imageFormat, resizeImage, resizeImageDataUri)
import Simplex.Chat.Mobile.File (cChatImageClose, cChatImageNextFrame, cChatImageOpen, cChatPrepareImage)
import Simplex.Chat.Picture (CallKind (..), Failure (..), ImageHeader (ImageHeader), Input (..), Limits (..), PixelFormat (..), PrepareFormat (..), PrepareOutput (..), TimeLimit (..), closeFrames, displayBox, framesSize, nextFrame, open, openHeader, pickedLimits, prepare, prepareOne, previewLimits, sandboxNowNs, withSession)
import System.Exit (exitFailure)
import System.Directory (createDirectoryIfMissing, getFileSize, getTemporaryDirectory, listDirectory)
import System.Environment (getArgs, getExecutablePath, lookupEnv)
import System.FilePath (takeBaseName, (</>))
import System.Info (arch, os)
import System.Process (readProcess)
import Text.Printf (printf)

foreign import ccall unsafe "getrusage" c_getrusage :: CInt -> Ptr Word8 -> IO CInt

foreign import ccall safe "sandbox_start" sandboxStart :: Ptr () -> Word32 -> Word32 -> Word32 -> Word64 -> Ptr () -> IO CInt

foreign import ccall safe "sandbox_next" sandboxNext :: Ptr () -> Word64 -> Word32 -> Ptr Word8 -> CSize -> Word32 -> Ptr Word32 -> IO CInt

foreign import ccall unsafe "sandbox_memory_bytes" sandboxMemoryBytes :: Ptr () -> IO Word64

foreign import ccall unsafe "sandbox_initial_memory" sandboxInitialMemory :: IO Word64

data Workload = Workload {picture :: String, file :: FilePath}

main :: IO ()
main =
  getArgs >>= \case
    ["--memory", variant, path] -> peakAfter variant path >>= print
    ["--quality", corpus, out] -> quality corpus out
    ["--previews", corpus, report] -> previews corpus report
    [report] -> benchmark report
    _ -> benchmark "picture-bench.md"

benchmark :: FilePath -> IO ()
benchmark report = do
  dir <- (</> "picture-bench") <$> getTemporaryDirectory
  createDirectoryIfMissing True dir
  workloads <- generated dir
  base <- childPeak "none" ""
  rows <- forM workloads $ \w@Workload {file} -> do
    replicateM_ warmups $ masterSend file >> branchSend file
    sends <- replicateM rounds $ (,) <$> timed (masterSend file) <*> timed (branchSend file)
    displays <- replicateM rounds $ timed (branchShow file)
    [masterPeak, branchPeak] <- mapM (`childPeak` file) ["master", "branch"]
    row w (map fst sends) (map snd sends) displays masterPeak branchPeak
  shownRows <- forM shownOnly $ \Workload {picture, file} -> do
    replicateM_ warmups $ branchShow file
    displays <- replicateM rounds $ timed (branchShow file)
    size <- getFileSize file
    pure $ printf "| %s, %.1f MB | %s |" picture (fromIntegral size / 1e6 :: Double) (spread displays)
  let table =
        [ "### Picture benchmark, " <> os <> " " <> arch,
          "",
          printf "%d rounds after %d warm-up rounds; times in ms, median (min to max); peak RSS of a process in MiB, %s without a picture." rounds warmups (mib base),
          "",
          "| Picture | Master's send | Branch's send | Branch / master | Master's peak | Branch's peak | Branch's show |",
          "|---|---|---|---|---|---|---|"
        ]
          <> rows
          <> ["", "| Picture that master cannot decode | Branch's show |", "|---|---|"]
          <> shownRows
  writeFile report $ unlines table
  putStr $ unlines table

rounds, warmups :: Int
rounds = 7
warmups = 2

quality :: FilePath -> FilePath -> IO ()
quality corpus out = do
  names <- sort <$> listDirectory corpus
  rows <- fmap concat $ forM names \source -> do
    input <- B.readFile $ corpus </> source
    let name = takeBaseName source
    createDirectoryIfMissing True $ out </> name
    fmap concat $ forM qualityOutputs \(kind, output) -> forM [("master", masterOutput), ("branch", branchOutput)] \(pipeline, prepared) ->
      prepared input output >>= \case
        Left e -> pure $ intercalate "\t" [name, pipeline, kind, "", "", e]
        Right bytes -> case encodedBytes bytes of
          Left e -> pure $ intercalate "\t" [name, pipeline, kind, "", show (B.length bytes), e]
          Right encoded -> do
            let path = out </> name </> pipeline <> "-" <> kind <> (if "\x89PNG" `B.isPrefixOf` encoded then ".png" else ".jpg")
            B.writeFile path encoded
            pure $ intercalate "\t" [name, pipeline, kind, path, show (B.length bytes), ""]
  writeFile (out </> "outputs.tsv") $ unlines rows
  sends <- forM names \source -> do
    let path = corpus </> source
    times <- forM [masterSend, branchSend] \send -> either (const Nothing) Just <$> tryIO (timed $ send path)
    peaks <- forM ["master", "branch"] \variant -> either (const Nothing) Just <$> tryIO (childPeak variant path)
    shown <- either (const Nothing) (Just . median) <$> tryIO (replicateM 3 $ timed $ branchShow path)
    pure $ intercalate "\t" $ takeBaseName source : map (maybe "" (printf "%.0f")) times <> map (maybe "" mib) peaks <> [maybe "" (printf "%.0f") shown]
  writeFile (out </> "sends.tsv") $ unlines sends
  where
    tryIO :: IO a -> IO (Either IOException a)
    tryIO = try
    encodedBytes bytes
      | "data:image/" `B.isPrefixOf` bytes = B64.decode $ B.drop 1 $ snd $ B.breakSubstring "," bytes
      | otherwise = Right bytes

qualityOutputs :: [(String, PrepareOutput)]
qualityOutputs = [("largest", PrepareFile PrepareAuto 67108864), ("image", PrepareFile PrepareAuto 261120), ("preview", PrepareDataUri 14000)]

masterOutput :: B.ByteString -> PrepareOutput -> IO (Either String B.ByteString)
masterOutput input output = runExceptT $ do
  (img, profile) <- ExceptT $ decodeResizable input
  fmap LB.toStrict $ ExceptT $ case output of
    PrepareDataUri maxSize -> resizeImageDataUri (fromIntegral maxSize) img profile
    PrepareFile _ maxSize -> resizeImage (imageFormat img) (fromIntegral maxSize) img profile

branchOutput :: B.ByteString -> PrepareOutput -> IO (Either String B.ByteString)
branchOutput input = prepareOne pickedLimits (InputBytes input) False

generated :: FilePath -> IO [Workload]
generated dir = do
  progressive <- encodeRGB 90 Nothing $ photo 4032 3024
  let pictures =
        [ ("photo, baseline JPEG", LB.toStrict $ encodeJpegAtQuality 92 $ convertImage $ photo 4320 4320),
          ("photo, progressive JPEG", progressive),
          ("screenshot, PNG", LB.toStrict $ encodePng $ screenshot 5120 2880),
          ("transparent, PNG", LB.toStrict $ encodePng $ transparent 2000 2000)
        ]
  written <- forM (zip [1 :: Int ..] pictures) $ \(i, (name, bytes)) -> do
    let path = dir </> show i
    B.writeFile path bytes
    pure Workload {picture = name, file = path}
  pure $ written <> [Workload name ("tests/fixtures" </> name) | name <- ["test.jpg", "logo-large-rgba.png", "preview-issue1.png"]]

previews :: FilePath -> FilePath -> IO ()
previews corpus report = do
  names <- sort <$> listDirectory corpus
  initial <- sandboxInitialMemory
  corpusRows <- forM names \source -> previewRow initial (takeBaseName source) =<< B.readFile (corpus </> source)
  generatedRows <- forM generatedPreviewSources $ uncurry (previewRow initial)
  cwebp <- fromMaybe "cwebp" <$> lookupEnv "CWEBP"
  dir <- (</> "picture-previews") <$> getTemporaryDirectory
  createDirectoryIfMissing True dir
  webp <- losslessWebp cwebp dir 2048 2048
  edgeRows <- forM (edgePreviews webp) (edgeRow initial)
  let rows = corpusRows <> generatedRows
      refused = [name | (name, False, _) <- rows]
      table =
        [ "### Previews within previewLimits, " <> os <> " " <> arch,
          "",
          printf "Each picture prepared as a send with picked limits (its preview within 14000 characters), then its preview opened as received with previewLimits, %d rounds; times in ms, median (max), or the first failure and its time; open is the probe and the start, frame and open in a box of 4320 x 4320. Memory: the module's linear memory after a header read, and after the open, the start and the frame of a display, in KiB above its initial %d KiB, with 64 KiB of input, 512 MiB of memory and 10 s allowed." previewRounds (initial `div` 1024),
          "",
          "| Picture | Preview | Header read | Open | Frame | Memory: header; open, start, frame |",
          "|---|---|---|---|---|---|"
        ]
          <> [cells | (_, _, cells) <- rows]
          <> ["", printf "%d previews, %d refused: %s" (length rows) (length refused) (intercalate ", " refused)]
          <> [ "",
               "### Previews at the edges of 64 KiB and 2048 x 2048 pixels, " <> os <> " " <> arch,
               "",
               printf "Memory as above, in KiB above the initial %d KiB, and the peak in MiB with the initial memory; an animation's frames are 3 calls of next. Times with previewLimits and 64 KiB of input, one round." (initial `div` 1024),
               "",
               "| Input | Size | Bytes | Memory: header; open, start, frames | Peak, MiB | Header read | Open | Frame |",
               "|---|---|---|---|---|---|---|---|"
             ]
          <> edgeRows
  writeFile report $ unlines table
  putStr $ unlines table
  unless (null refused) exitFailure

previewRounds :: Int
previewRounds = 3

previewRow :: Word64 -> String -> B.ByteString -> IO (String, Bool, String)
previewRow initial name input =
  prepare pickedLimits (InputBytes input) displayBox False (const [PrepareDataUri 14000]) >>= \case
    Right (_, [Right uri]) -> do
      let preview = either (const B.empty) id $ B64.decode $ B.drop 1 $ snd $ B.breakSubstring "," uri
      headers <- replicateM previewRounds $ called $ openHeader previewLimits (InputBytes preview)
      size <- headerSize previewLimits (InputBytes preview)
      shown <- replicateM previewRounds $ displayedIn previewLimits (InputBytes preview)
      memory <- memoryCell initial (InputBytes preview) 0 1
      let frames = concatMap snd shown
          passed = all (either (const False) (const True) . snd) (headers <> map fst shown <> frames) && length frames == previewRounds
      pure (name, passed, printf "| %s | %s, %d characters, %d bytes | %s | %s | %s | %s |" name size (B.length uri) (B.length preview) (cellOf headers) (cellOf $ map fst shown) (cellOf frames) (fst memory))
    Right (_, [Left e]) -> pure (name, False, printf "| %s | not prepared: %s |" name e)
    Right _ -> pure (name, False, printf "| %s | not prepared as one preview |" name)
    Left e -> pure (name, False, printf "| %s | not prepared: %s |" name (show e))

headerSize :: Limits -> Input -> IO String
headerSize limits input = either (const "no header") (\(_, ImageHeader _ w h _ _ _) -> printf "%d x %d" w h) <$> openHeader limits input

edgeRow :: Word64 -> (String, B.ByteString, Word32, Int) -> IO String
edgeRow initial (name, input, playback, frameCount) = do
  let timedLimits = previewLimits {maxFileBytes = 65536}
  size <- headerSize memoryLimits (InputBytes input)
  memory <- memoryCell initial (InputBytes input) playback frameCount
  headers <- called $ openHeader timedLimits (InputBytes input)
  shown <- displayedIn timedLimits (InputBytes input)
  pure $ printf "| %s | %s | %d | %s | %s | %s | %s | %s |" name size (B.length input) (fst memory) (snd memory) (cellOf [headers]) (cellOf [fst shown]) (cellOf $ snd shown)

memoryLimits :: Limits
memoryLimits = previewLimits {maxFileBytes = 65536, memoryMB = 512, displayTime = TimeLimit 10000 0 10000}

memoryCell :: Word64 -> Input -> Word32 -> Int -> IO (String, String)
memoryCell initial input playback frameCount = do
  headerBytes <- headerMemory input
  shownBytes <- displayMemory input playback frameCount
  let above bytes = show ((toInteger bytes - toInteger initial) `div` 1024)
      cell = either show above headerBytes <> "; " <> either show (intercalate ", " . map above) shownBytes
      peak = either (const "-") (\bytes -> printf "%.1f" (fromIntegral (maximum bytes) / 1048576 :: Double)) shownBytes
  pure (cell, peak)

headerMemory :: Input -> IO (Either Failure Word64)
headerMemory input = withSession CallHeader memoryLimits input \session _ _ _ _ _ ->
  liftIO $ withForeignPtr session (sandboxMemoryBytes . castPtr) <* finalizeForeignPtr session

displayMemory :: Input -> Word32 -> Int -> IO (Either Failure [Word64])
displayMemory input playback frameCount = withSession CallDisplay memoryLimits input \session _ _ stepMs _ _ -> do
  r <- liftIO $ withForeignPtr session \s -> allocaBytes 16 \framesRecord -> do
    deadline <- (+ fromIntegral stepMs * 1000000) <$> sandboxNowNs
    opened <- sandboxMemoryBytes (castPtr s)
    started <- sandboxStart (castPtr s) 4320 4320 playback deadline framesRecord
    if started /= 0
      then pure $ Left $ FRefused $ "start: status " <> show started
      else do
        w <- peekByteOff framesRecord 8 :: IO Word32
        h <- peekByteOff framesRecord 12 :: IO Word32
        afterStart <- sandboxMemoryBytes (castPtr s)
        statuses <- allocaBytes (fromIntegral w * fromIntegral h * 4) \pixels -> with 0 \duration ->
          replicateM frameCount $ sandboxNext (castPtr s) deadline 0 pixels (fromIntegral w * 4) h duration
        afterFrames <- sandboxMemoryBytes (castPtr s)
        pure $ case filter (/= 0) statuses of
          status : _ -> Left $ FRefused $ "frame: status " <> show status
          [] -> Right [opened, afterStart, afterFrames]
  liftIO $ finalizeForeignPtr session
  ExceptT $ pure r

displayedIn :: Limits -> Input -> IO ((Double, Either Failure ()), [(Double, Either Failure ())])
displayedIn limits input = do
  start <- getMonotonicTime
  r <- open limits input (4320, 4320)
  end <- getMonotonicTime
  let opened = ((end - start) * 1000, () <$ r)
  case r of
    Left _ -> pure (opened, [])
    Right (_, frames) -> do
      let (fw, fh) = framesSize frames
      shownFrame <- allocaBytes (fw * fh * 4) \pixels -> called $ nextFrame frames PremultipliedRGBA pixels (fw * 4) fh
      closeFrames frames
      pure (opened, [shownFrame])

called :: IO (Either Failure a) -> IO (Double, Either Failure ())
called action = do
  start <- getMonotonicTime
  r <- action
  end <- getMonotonicTime
  pure ((end - start) * 1000, () <$ r)

cellOf :: [(Double, Either Failure ())] -> String
cellOf calls = case [(ms, e) | (ms, Left e) <- calls] of
  (ms, e) : _ -> printf "%s after %.1f" (show e) ms
  []
    | null calls -> "-"
    | otherwise -> let ts = map fst calls in printf "%.1f (%.1f)" (median ts) (maximum ts)

generatedPreviewSources :: [(String, B.ByteString)]
generatedPreviewSources =
  [ ("flat 4320 x 4320 PNG", LB.toStrict $ encodePng $ generateImage (\_ _ -> PixelRGB8 40 120 200) 4320 4320),
    ("gradient 4320 x 4320 PNG", LB.toStrict $ encodePng $ generateImage (\x y -> PixelRGB8 (fromIntegral $ x `div` 17) (fromIntegral $ y `div` 17) 128) 4320 4320),
    ("screenshot 5120 x 2880 PNG", LB.toStrict $ encodePng $ screenshot 5120 2880),
    ("screenshot 1179 x 2556 PNG", LB.toStrict $ encodePng $ androidScreenshot 1179 2556),
    ("transparent 2000 x 2000 PNG", LB.toStrict $ encodePng $ transparent 2000 2000),
    ("photo 4032 x 3024 JPEG", LB.toStrict $ encodeJpegAtQuality 90 $ convertImage $ ellipses 4032 3024),
    ("photo 4320 x 4320 JPEG", LB.toStrict $ encodeJpegAtQuality 92 $ convertImage $ photo 4320 4320)
  ]

edgePreviews :: B.ByteString -> [(String, B.ByteString, Word32, Int)]
edgePreviews webp =
  [ ("JPEG progressive 4:4:4, one DC scan", progressiveJpeg 2048 2048, 0, 1),
    ("PNG RGBA 16-bit", LB.toStrict $ encodePng (generateImage (\_ _ -> PixelRGBA16 0 0 0 0) 2048 2048 :: Image PixelRGBA16), 0, 1),
    ("PNG RGBA 16-bit interlaced", interlacedPng 2048 2048, 0, 1),
    ("BMP RLE8", rleBmp 2048 2048, 0, 1),
    ("GIF", LB.toStrict $ encodeGifImage (generateImage (\_ _ -> 0) 2048 2048 :: Image Pixel8), 0, 1),
    ("GIF animation, 2 frames restoring the previous", animatedGif 1920 1920, 1, 3),
    ("WebP lossless", webp, 0, 1),
    ("TIFF RGBA 16-bit Deflate, one strip", tiff16 False 2048 2048, 0, 1),
    ("TIFF RGBA 16-bit Deflate, one tile", tiff16 True 2048 2048, 0, 1)
  ]

losslessWebp :: FilePath -> FilePath -> Int -> Int -> IO B.ByteString
losslessWebp cwebp dir w h = do
  let ppm = dir </> "flat.ppm"
      webp = dir </> "flat.webp"
  B.writeFile ppm $ B8.pack (printf "P6\n%d %d\n255\n" w h) <> B.replicate (w * h * 3) 128
  _ <- readProcess cwebp ["-quiet", "-lossless", ppm, "-o", webp] ""
  B.readFile webp

progressiveJpeg :: Int -> Int -> B.ByteString
progressiveJpeg w h =
  LB.toStrict $ BB.toLazyByteString $
    marker 0xD8
      <> segment 0xDB (BB.word8 0 <> BB.byteString (B.replicate 64 1))
      <> segment 0xC2 (BB.word8 8 <> BB.word16BE (fromIntegral h) <> BB.word16BE (fromIntegral w) <> BB.word8 3 <> foldMap (\c -> BB.word8 c <> BB.word8 0x11 <> BB.word8 0) [1, 2, 3])
      <> segment 0xC4 (BB.word8 0 <> BB.word8 1 <> BB.byteString (B.replicate 16 0))
      <> segment 0xDA (BB.word8 3 <> foldMap (\c -> BB.word8 c <> BB.word8 0) [1, 2, 3] <> BB.word8 0 <> BB.word8 0 <> BB.word8 0)
      <> BB.byteString (B.replicate ((3 * blocks + 7) `div` 8) 0)
      <> marker 0xD9
  where
    blocks = ((w + 7) `div` 8) * ((h + 7) `div` 8)
    marker m = BB.word8 0xFF <> BB.word8 m
    segment m body = let bytes = LB.toStrict $ BB.toLazyByteString body in marker m <> BB.word16BE (fromIntegral $ B.length bytes + 2) <> BB.byteString bytes

interlacedPng :: Int -> Int -> B.ByteString
interlacedPng w h = LB.toStrict $ BB.toLazyByteString $ BB.byteString (B.pack [137, 80, 78, 71, 13, 10, 26, 10]) <> pngChunk "IHDR" ihdr <> pngChunk "IDAT" idat <> pngChunk "IEND" LB.empty
  where
    ihdr = BB.toLazyByteString $ BB.word32BE (fromIntegral w) <> BB.word32BE (fromIntegral h) <> BB.word8 16 <> BB.word8 6 <> BB.word8 0 <> BB.word8 0 <> BB.word8 1
    idat = Z.compressWith Z.defaultCompressParams {Z.compressLevel = Z.bestCompression} $ LB.replicate (sum passBytes) 0
    passBytes = [fromIntegral $ rows * (1 + columns * 8) | (x0, y0, dx, dy) <- adam7, let columns = passSide w x0 dx, let rows = passSide h y0 dy, columns > 0, rows > 0]
    passSide side start step = max 0 $ (side - start + step - 1) `div` step
    adam7 = [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)] :: [(Int, Int, Int, Int)]

pngChunk :: B.ByteString -> LB.ByteString -> BB.Builder
pngChunk name body = BB.word32BE (fromIntegral $ LB.length body) <> BB.lazyByteString typed <> BB.word32BE (crc32 typed)
  where
    typed = LB.fromStrict name <> body

crc32 :: LB.ByteString -> Word32
crc32 = complement . LB.foldl' step 0xFFFFFFFF
  where
    step c byte = crcTable VS.! fromIntegral ((c `xor` fromIntegral byte) .&. 0xFF) `xor` (c `shiftR` 8)

crcTable :: VS.Vector Word32
crcTable = VS.generate 256 \n -> iterate (\c -> if c .&. 1 == 1 then 0xEDB88320 `xor` (c `shiftR` 1) else c `shiftR` 1) (fromIntegral n) !! 8

rleBmp :: Int -> Int -> B.ByteString
rleBmp w h = LB.toStrict $ BB.toLazyByteString $ fileHeader <> infoHeader <> palette <> pixels
  where
    runs = runLengths w
    rowRuns = foldMap (\n -> BB.word8 (fromIntegral n) <> BB.word8 0) runs
    pixels = mconcat (replicate (h - 1) (rowRuns <> BB.word8 0 <> BB.word8 0)) <> rowRuns <> BB.word8 0 <> BB.word8 1
    pixelBytes = h * (2 * length runs + 2)
    offset = 14 + 40 + 1024
    fileHeader = BB.string7 "BM" <> BB.word32LE (fromIntegral $ offset + pixelBytes) <> BB.word32LE 0 <> BB.word32LE (fromIntegral offset)
    infoHeader = BB.word32LE 40 <> BB.int32LE (fromIntegral w) <> BB.int32LE (fromIntegral h) <> BB.word16LE 1 <> BB.word16LE 8 <> BB.word32LE 1 <> BB.word32LE (fromIntegral pixelBytes) <> BB.word32LE 2835 <> BB.word32LE 2835 <> BB.word32LE 256 <> BB.word32LE 0
    palette = foldMap (\i -> BB.word8 i <> BB.word8 i <> BB.word8 i <> BB.word8 0) [0 .. 255]
    runLengths n = if n > 255 then 255 : runLengths (n - 255) else [n]

animatedGif :: Int -> Int -> B.ByteString
animatedGif w h = either error LB.toStrict $ encodeComplexGifImage GifEncode {geWidth = w, geHeight = h, gePalette = Just greyPalette, geBackground = Nothing, geLooping = LoopingForever, geFrames = replicate 2 restoring}
  where
    restoring = GifFrame {gfXOffset = 0, gfYOffset = 0, gfPalette = Nothing, gfTransparent = Nothing, gfDelay = 10, gfDisposal = DisposalRestorePrevious, gfPixels = generateImage (\_ _ -> 0) w h}

tiff16 :: Bool -> Int -> Int -> B.ByteString
tiff16 tiled w h = LB.toStrict $ BB.toLazyByteString $ BB.string7 "II" <> BB.word16LE 42 <> BB.word32LE ifdAt <> BB.lazyByteString chunk <> padding <> mconcat (replicate 4 $ BB.word16LE 16) <> ifd
  where
    chunk = Z.compressWith Z.defaultCompressParams {Z.compressLevel = Z.bestCompression} $ LB.replicate (fromIntegral $ w * h * 8) 0
    chunkEnd = 8 + fromIntegral (LB.length chunk) :: Word32
    padding = if odd chunkEnd then BB.word8 0 else mempty
    bitsAt = chunkEnd + if odd chunkEnd then 1 else 0
    ifdAt = bitsAt + 8
    short value = BB.word16LE 3 <> BB.word32LE 1 <> BB.word16LE value <> BB.word16LE 0
    long value = BB.word16LE 4 <> BB.word32LE 1 <> BB.word32LE value
    placement
      | tiled = [(322, long $ fromIntegral w), (323, long $ fromIntegral h), (324, long 8), (325, long $ fromIntegral $ LB.length chunk)]
      | otherwise = [(273, long 8), (278, long $ fromIntegral h), (279, long $ fromIntegral $ LB.length chunk)]
    entries =
      [ (256, long $ fromIntegral w),
        (257, long $ fromIntegral h),
        (258, BB.word16LE 3 <> BB.word32LE 4 <> BB.word32LE bitsAt),
        (259, short 8),
        (262, short 2),
        (277, short 4),
        (284, short 1),
        (338, short 2)
      ]
        <> placement
    ifd = BB.word16LE (fromIntegral $ length entries) <> foldMap (\(tag, value) -> BB.word16LE tag <> value) (sortOn fst entries) <> BB.word32LE 0

ellipses :: Int -> Int -> Image PixelRGB8
ellipses w h = Image w h $ VS.create do
  v <- VSM.generate (w * h * 3) \i -> let (p, c) = i `divMod` 3 in gradient c (p `mod` w) (p `div` w)
  forM_ [0 .. 399 :: Int] \k -> do
    let r i = hash k i .&. 0xFFFF
        (ex, ey, ew, eh) = (r 1 `mod` w, r 2 `mod` h, 40 + r 3 `mod` 360, 40 + r 4 `mod` 360)
        inside x y = sq ((fromIntegral x + 0.5 - fromIntegral ex) / fromIntegral ew * 2 - 1) + sq ((fromIntegral y + 0.5 - fromIntegral ey) / fromIntegral eh * 2 - 1) <= (1 :: Double)
    forM_ [ey .. min (h - 1) (ey + eh - 1)] \y -> forM_ [ex .. min (w - 1) (ex + ew - 1)] \x ->
      when (inside x y) $ forM_ [0 .. 2] \c -> VSM.write v ((y * w + x) * 3 + c) (fromIntegral $ r (5 + c))
  pure v
  where
    sq a = a * a
    gradient c x y =
      let t = fromIntegral (x * w + y * h) / fromIntegral (w * w + h * h) :: Double
          (from, to) = [(40, 230), (90, 180), (160, 90)] !! c
       in round $ fromIntegral from + t * fromIntegral (to - from :: Int)

androidScreenshot :: Int -> Int -> Image PixelRGBA8
androidScreenshot w h = generateImage pixel w h
  where
    pixel x y
      | y >= 40 && (y - 40) `mod` 48 < 18 && x >= 30 && (x - 30) `mod` 37 < 24 && x - (x - 30) `mod` 37 < w - 200 = PixelRGBA8 68 68 68 255
      | otherwise = PixelRGBA8 255 255 255 255

shownOnly :: [Workload]
shownOnly = [Workload "lossless WebP, 2048 x 396" "cbits/media-sandbox/libwebp/webp_js/test_webp_wasm.webp"]

photo :: Int -> Int -> Image PixelRGB8
photo w h = generateImage pixel w h
  where
    pixel x y =
      let n = noise x y
          t = 40 * (((x `div` 211) + 3 * (y `div` 157)) `mod` 5)
       in PixelRGB8 (level $ x * 200 `div` w + t + n) (level $ y * 200 `div` h + 2 * t `div` 3 + n) (level $ (x + y) * 120 `div` (w + h) + 160 - t + n)

screenshot :: Int -> Int -> Image PixelRGB8
screenshot = generateImage pixel
  where
    pixel x y
      | y `mod` 360 < 72 = PixelRGB8 236 239 244
      | y `mod` 24 < 14 && x `mod` 640 < 520 && hash (x `div` 3) (y `div` 3) .&. 3 == 0 = PixelRGB8 30 32 36
      | (x `div` 640) `mod` 3 == 1 = PixelRGB8 247 248 250
      | otherwise = PixelRGB8 255 255 255

transparent :: Int -> Int -> Image PixelRGBA8
transparent w h = generateImage pixel w h
  where
    pixel x y =
      let PixelRGB8 r g b = generatedPixel x y
       in PixelRGBA8 r g b (level $ x * 255 `div` w)
    generatedPixel x y = let n = noise x y in PixelRGB8 (level $ 60 + n) (level $ y * 255 `div` h + n) (level $ 200 + n)

noise :: Int -> Int -> Int
noise x y = hash x y .&. 31 - 16

hash :: Int -> Int -> Int
hash x y = let z = (x * 73856093) `xor` (y * 19349663) in ((z `xor` (z `shiftR` 13)) * 1274126177) `shiftR` 20

level :: Int -> Pixel8
level = fromIntegral . max 0 . min 255

masterSend :: FilePath -> IO Int
masterSend path = do
  fileBytes <- masterResize $ \img -> resizeImage (imageFormat img) 261120 img
  preview <- masterResize $ resizeImageDataUri 14000
  pure $ fromIntegral $ LB.length (LB64.encode fileBytes) + LB.length preview
  where
    masterResize :: (DynamicImage -> ColourProfile -> IO (Either String LB.ByteString)) -> IO LB.ByteString
    masterResize resize = runExceptT (ExceptT . uncurry resize =<< ExceptT (decodeResizable =<< B.readFile path)) >>= either (fail . ((path <> ": ") <>)) pure

branchSend :: FilePath -> IO Int
branchSend path = withCString path $ \cPath -> do
  json <- withCString "{\"picked\":true,\"square\":false,\"picture\":{\"maxSize\":261120,\"format\":\"auto\"},\"previewMaxSize\":14000}" $ cChatPrepareImage cPath (-1)
  s <- B.packCString json
  free json
  unless ("\"prepared\"" `B.isInfixOf` s) $ fail $ path <> ": " <> show s
  pure $ B.length s

branchShow :: FilePath -> IO Int
branchShow path = withCString path $ \cPath -> allocaArray 7 $ \info -> do
  image <- cChatImageOpen cPath nullPtr nullPtr 0 1080 1920 info
  status : w : h : _ <- map fromIntegral <$> peekArray 3 info
  when (image == nullPtr || status /= (0 :: Int)) $ fail $ path <> ": status " <> show status
  duration <- allocaBytes (w * h * 4) $ \pixels -> cChatImageNextFrame image pixels (fromIntegral $ w * 4) (fromIntegral h) 0
  cChatImageClose image
  when (duration < 0) $ fail $ path <> ": no frame"
  pure $ w * h

timed :: IO Int -> IO Double
timed action = do
  start <- getMonotonicTime
  n <- action
  end <- n `seq` getMonotonicTime
  pure $ (end - start) * 1000

peakAfter :: String -> FilePath -> IO Integer
peakAfter variant path = do
  case variant of
    "master" -> () <$ masterSend path
    "branch" -> () <$ branchSend path
    _ -> pure ()
  if os == "linux"
    then do
      status <- readFile "/proc/self/status"
      case [kb | ["VmHWM:", kb, "kB"] <- map words $ lines status] of
        kb : _ -> pure $ read kb * 1024
        [] -> fail "no VmHWM in /proc/self/status"
    else allocaBytes 256 $ \usage -> do
      _ <- c_getrusage 0 usage
      toInteger <$> (peekByteOff usage 32 :: IO CLong)

childPeak :: String -> FilePath -> IO Integer
childPeak variant path = do
  exe <- getExecutablePath
  read <$> readProcess exe ["--memory", variant, path] ""

row :: Workload -> [Double] -> [Double] -> [Double] -> Integer -> Integer -> IO String
row Workload {picture, file} masters branches displays masterPeak branchPeak = do
  size <- getFileSize file
  pure $
    printf
      "| %s, %.1f MB | %s | %s | %.2f | %s | %s | %s |"
      picture
      (fromIntegral size / 1e6 :: Double)
      (spread masters)
      (spread branches)
      (median branches / median masters)
      (mib masterPeak)
      (mib branchPeak)
      (spread displays)

spread :: [Double] -> String
spread ts = printf "%.0f (%.0f to %.0f)" (median ts) (minimum ts) (maximum ts)

median :: [Double] -> Double
median ts = sort ts !! (length ts `div` 2)

mib :: Integer -> String
mib n = printf "%.0f" (fromIntegral n / 1048576 :: Double)
