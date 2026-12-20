{-# LANGUAGE BlockArguments #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}

module Main where

import Codec.Picture (DynamicImage, Image (..), Pixel8, PixelRGB8 (..), PixelRGBA8 (..), generateImage, pixelMap)
import Codec.Picture.Bitmap (encodeBitmap)
import Codec.Picture.Gif (encodeGifImage)
import Codec.Picture.JPEGTurbo (encodeRGB)
import Codec.Picture.Jpg (encodeJpegAtQuality)
import Codec.Picture.Png (encodePng)
import Codec.Picture.Types (convertImage)
import qualified Codec.Compression.Zlib as Z
import Control.Exception (IOException, try)
import Control.Monad (forM, forM_, replicateM, replicateM_, unless, when)
import Control.Monad.Except (ExceptT (..), runExceptT)
import Control.Monad.IO.Class (liftIO)
import Data.Bits (shiftR, xor, (.&.))
import qualified Data.ByteString as B
import qualified Data.ByteString.Base64 as B64
import qualified Data.ByteString.Base64.Lazy as LB64
import qualified Data.ByteString.Builder as BB
import qualified Data.ByteString.Char8 as BC
import qualified Data.ByteString.Internal as BI
import qualified Data.ByteString.Lazy as LB
import Data.List (intercalate, sort)
import Data.Maybe (fromMaybe)
import qualified Data.Vector.Storable as VS
import qualified Data.Vector.Storable.Mutable as VSM
import Foreign (Ptr, Word64, Word8, allocaArray, allocaBytes, castPtr, finalizeForeignPtr, free, nullPtr, peekArray, peekByteOff, withForeignPtr)
import Foreign.C (CInt (..), CLong, withCString)
import GHC.Clock (getMonotonicTime)
import Simplex.Chat.Image (ColourProfile, decodeResizable, imageFormat, resizeImage, resizeImageDataUri)
import Simplex.Chat.Mobile.File (cChatImageClose, cChatImageNextFrame, cChatImageOpen, cChatPrepareImage)
import Simplex.Chat.Picture (CallKind (..), Failure, ImageHeader (ImageHeader), Input (..), Limits, PixelFormat (..), PrepareFormat (..), PrepareOutput (..), closeFrames, displayBox, framesSize, nextFrame, open, openHeader, othersLimits, pickedLimits, pickedWithin, prepare, prepareOne, withSession)
import System.Directory (createDirectoryIfMissing, getFileSize, getTemporaryDirectory, listDirectory, removeFile)
import System.Environment (getArgs, getExecutablePath, lookupEnv)
import System.FilePath (takeBaseName, (</>))
import System.IO (IOMode (..), hPutBuf, withBinaryFile)
import System.Info (arch, os)
import System.Process (readProcess)
import Text.Printf (printf)

foreign import ccall unsafe "getrusage" c_getrusage :: CInt -> Ptr Word8 -> IO CInt

foreign import ccall unsafe "sandbox_memory_bytes" c_sandboxMemoryBytes :: Ptr () -> IO Word64

foreign import ccall unsafe "sandbox_initial_memory" c_sandboxInitialMemory :: IO Word64

data Workload = Workload {picture :: String, file :: FilePath}

main :: IO ()
main =
  getArgs >>= \case
    ["--memory", variant, path] -> peakAfter variant path >>= print
    ["--quality", corpus, out] -> quality corpus out
    ["--deadlines", report] -> deadlines report
    ["--previews", corpus, report] -> previews corpus report
    ["--header-memory", report] -> headerMemories report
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
    pure $ intercalate "\t" $ takeBaseName source : map (maybe "" (printf "%.0f")) times <> map (maybe "" mib) peaks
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

deadlines :: FilePath -> IO ()
deadlines report = do
  dir <- (</> "picture-deadlines") <$> getTemporaryDirectory
  createDirectoryIfMissing True dir
  cwebp <- fromMaybe "cwebp" <$> lookupEnv "CWEBP"
  let path = dir </> "input"
  scaleRows <- forM a34Sends \(name, a34Ms, bytes) -> do
    B.writeFile path bytes
    replicateM_ warmups $ branchSend path
    sends <- replicateM rounds $ timed (branchSend path)
    pure $ printf "| %s, %.1f MB | %.1f | %s | %.2f |" name (fromIntegral (B.length bytes) / 1e6 :: Double) a34Ms (spread sends) (a34Ms / median sends)
  edgeRows <- fmap concat $ forM edges \edge@Edge {side = (w, h)} -> do
    let img = photo w h
    forM (edgeInputs cwebp dir img) \(format, write) -> do
      write path
      edgeRow edge format path <* removeFile path
  let table =
        [ "### Deadline benchmark, " <> os <> " " <> arch,
          "",
          printf "The pictures of the A34's send benchmark (16 Dec, run 49735962601, the median of its two rounds with all patches), redrawn here: %d rounds after %d warm-up rounds, times in ms, median (min to max)." rounds warmups,
          "",
          "| Picture | A34's send | This runner's send | A34 / runner |",
          "|---|---|---|---|"
        ]
          <> scaleRows
          <> [ "",
               printf "The slowest legitimate inputs at the edges of each limit set, %d rounds; times in ms, median (max), or the first failure and its time. Open is the probe and the start; frame and open in a box of 4320 x 4320; prepare as a link preview with othersLimits, and as a send with picked limits of 512 MiB, as on phones." edgeRounds,
               "",
               "| Input | Limits, size | MB | Header read | Open | Frame | Prepare |",
               "|---|---|---|---|---|---|---|"
             ]
          <> edgeRows
  writeFile report $ unlines table
  putStr $ unlines table

edgeRounds :: Int
edgeRounds = 3

data Edge = Edge {limitsName :: String, edgeLimits :: Limits, side :: (Int, Int), outputs :: [PrepareOutput]}

edges :: [Edge]
edges =
  [ Edge "others" othersLimits (4320, 4320) [PrepareDataUri 14000],
    Edge "picked" picked (8160, 6120) sent,
    Edge "picked" picked (16320, 12240) sent,
    Edge "picked" picked (16383, 16383) sent
  ]
  where
    picked = pickedWithin 512
    sent = [PrepareFile PrepareAuto 261120, PrepareDataUri 14000]

edgeInputs :: FilePath -> FilePath -> Image PixelRGB8 -> [(String, FilePath -> IO ())]
edgeInputs cwebp dir img =
  [ ("JPEG baseline", \p -> LB.writeFile p $ encodeJpegAtQuality 92 $ convertImage img),
    ("JPEG progressive", \p -> B.writeFile p =<< encodeRGB 90 Nothing img),
    ("PNG", \p -> LB.writeFile p $ encodePng img),
    ("WebP lossy", webp ["-q", "90", "-segments", "1", "-partition_limit", "100"]),
    ("WebP lossless", webp ["-lossless"]),
    ("GIF", \p -> LB.writeFile p $ encodeGifImage $ pixelMap (\(PixelRGB8 _ g _) -> g) img),
    ("BMP", \p -> LB.writeFile p $ encodeBitmap img),
    ("TIFF Deflate", \p -> LB.writeFile p $ deflateTiff img)
  ]
  where
    webp options p = do
      let ppm = dir </> "source.ppm"
      writePpm ppm img
      _ <- readProcess cwebp (["-quiet", "-mt"] <> options <> [ppm, "-o", p]) ""
      removeFile ppm

edgeRow :: Edge -> String -> FilePath -> IO String
edgeRow Edge {limitsName, edgeLimits, side = (w, h), outputs} format path = do
  size <- getFileSize path
  headers <- replicateM edgeRounds $ called $ openHeader edgeLimits (InputFile path)
  shown <- replicateM edgeRounds displayed
  prepared <- replicateM edgeRounds $ called $ prepare edgeLimits (InputFile path) displayBox False (const outputs)
  pure $ printf "| %s | %s, %d x %d | %.1f | %s | %s | %s | %s |" format limitsName w h (fromIntegral size / 1e6 :: Double) (cell headers) (cell $ map fst shown) (cell $ concatMap snd shown) (cell prepared)
  where
    displayed = displayedIn edgeLimits (InputFile path)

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

previews :: FilePath -> FilePath -> IO ()
previews corpus report = do
  names <- sort <$> listDirectory corpus
  corpusRows <- forM names \source -> previewRow (takeBaseName source) =<< B.readFile (corpus </> source)
  generatedRows <- forM generatedPreviewSources \(name, bytes) -> previewRow name bytes
  let table =
        [ "### Preview benchmark, " <> os <> " " <> arch,
          "",
          printf "Each picture prepared as a send with picked limits (its file within 261120 bytes, its preview within 14000 characters), then its preview and its file opened with othersLimits, %d rounds; times in ms, median (max), or the first failure and its time; the header read also with the module's memory after it; open is the probe and the start, frame and open in a box of 4320 x 4320." edgeRounds,
          "",
          "| Picture | Preview | Header read, memory | Open | Frame | File | Header read, memory | Open | Frame |",
          "|---|---|---|---|---|---|---|---|---|"
        ]
          <> corpusRows
          <> generatedRows
  writeFile report $ unlines table
  putStr $ unlines table

previewRow :: String -> B.ByteString -> IO String
previewRow name input =
  prepare pickedLimits (InputBytes input) displayBox False (const [PrepareFile PrepareAuto 261120, PrepareDataUri 14000]) >>= \case
    Right (_, [Right sent, Right uri]) -> do
      let preview = either (const B.empty) id $ B64.decode $ B.drop 1 $ snd $ B.breakSubstring "," uri
      (previewSize, previewHeader, previewOpen, previewFrame) <- receivedCells preview
      (sentSize, sentHeader, sentOpen, sentFrame) <- receivedCells sent
      pure $
        printf
          "| %s | %s, %d characters | %s | %s | %s | %s, %d bytes | %s | %s | %s |"
          name
          previewSize
          (B.length uri)
          previewHeader
          previewOpen
          previewFrame
          sentSize
          (B.length sent)
          sentHeader
          sentOpen
          sentFrame
    Right _ -> pure $ printf "| %s | not prepared as a still |" name
    Left e -> pure $ printf "| %s | not prepared: %s |" name (show e)

receivedCells :: B.ByteString -> IO (String, String, String, String)
receivedCells bytes = do
  headers <- replicateM edgeRounds $ called $ openHeader othersLimits (InputBytes bytes)
  size <- either (const "no header") (\(_, ImageHeader _ w h _ _ _) -> printf "%d x %d" w h) <$> openHeader othersLimits (InputBytes bytes)
  memory <- headerMemory othersLimits (InputBytes bytes)
  shown <- replicateM edgeRounds $ displayedIn othersLimits (InputBytes bytes)
  pure (size, cellOf "%.1f" headers <> ", " <> memory, cellOf "%.1f" $ map fst shown, cellOf "%.1f" $ concatMap snd shown)

headerMemory :: Limits -> Input -> IO String
headerMemory limits input =
  either show (\b -> printf "%.1f MiB" (fromIntegral b / 1048576 :: Double))
    <$> withSession CallHeader limits input (\session _ _ _ _ _ -> liftIO $ withForeignPtr session (c_sandboxMemoryBytes . castPtr) <* finalizeForeignPtr session)

headerMemories :: FilePath -> IO ()
headerMemories report = do
  dir <- (</> "picture-header-memory") <$> getTemporaryDirectory
  createDirectoryIfMissing True dir
  cwebp <- fromMaybe "cwebp" <$> lookupEnv "CWEBP"
  initial <- c_sandboxInitialMemory
  let path = dir </> "input"
  rows <- fmap concat $ forM edges \Edge {limitsName, edgeLimits, side = (w, h)} ->
    forM (edgeInputs cwebp dir $ photo w h) \(format, write) -> do
      write path
      size <- getFileSize path
      memory <- headerMemory edgeLimits (InputFile path)
      removeFile path
      pure $ printf "| %s | %s, %d x %d | %.1f | %s |" format limitsName w h (fromIntegral size / 1e6 :: Double) memory
  let table =
        [ "### Header read memory, " <> os <> " " <> arch,
          "",
          printf "The module's memory after a header read of each input of the deadline benchmark, or the read's failure; the module starts with %.1f MiB." (fromIntegral initial / 1048576 :: Double),
          "",
          "| Input | Limits, size | MB | Memory |",
          "|---|---|---|---|"
        ]
          <> rows
  writeFile report $ unlines table
  putStr $ unlines table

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

called :: IO (Either Failure a) -> IO (Double, Either Failure ())
called action = do
  start <- getMonotonicTime
  r <- action
  end <- getMonotonicTime
  pure ((end - start) * 1000, () <$ r)

cell :: [(Double, Either Failure ())] -> String
cell = cellOf "%.0f"

cellOf :: String -> [(Double, Either Failure ())] -> String
cellOf number calls = case [(ms, e) | (ms, Left e) <- calls] of
  (ms, e) : _ -> printf ("%s after " <> number) (show e) ms
  []
    | null calls -> "-"
    | otherwise -> let ts = map fst calls in printf (number <> " (" <> number <> ")") (median ts) (maximum ts)

a34Sends :: [(String, Double, B.ByteString)]
a34Sends =
  [ ("photo 4032 x 3024 JPEG", 2547.9, jpeg $ ellipses 4032 3024),
    ("photo 1600 x 1200 JPEG", 818.6, jpeg $ ellipses 1600 1200),
    ("screenshot 1179 x 2556 PNG", 1364.0, LB.toStrict $ encodePng $ androidScreenshot 1179 2556)
  ]
  where
    jpeg = LB.toStrict . encodeJpegAtQuality 90 . convertImage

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

writePpm :: FilePath -> Image PixelRGB8 -> IO ()
writePpm path Image {imageWidth, imageHeight, imageData} = withBinaryFile path WriteMode \h -> do
  B.hPut h $ BC.pack $ "P6\n" <> show imageWidth <> " " <> show imageHeight <> "\n255\n"
  VS.unsafeWith imageData \p -> hPutBuf h p (VS.length imageData)

deflateTiff :: Image PixelRGB8 -> LB.ByteString
deflateTiff Image {imageWidth = w, imageHeight = h, imageData} =
  BB.toLazyByteString $ header <> foldMap BB.lazyByteString strips <> padding <> BB.word16LE 8 <> BB.word16LE 8 <> BB.word16LE 8 <> foldMap BB.word32LE offsets <> foldMap BB.word32LE counts <> ifd
  where
    rowsPerStrip = 16
    rowBytes = w * 3
    strips = [Z.compress $ LB.fromStrict $ predicted y (min rowsPerStrip (h - y)) | y <- [0, rowsPerStrip .. h - 1]]
    predicted y n = let v = VS.generate (n * rowBytes) (difference (y * rowBytes)) in BI.fromForeignPtr0 (fst $ VS.unsafeToForeignPtr0 v) (VS.length v)
    difference start i
      | i `mod` rowBytes < 3 = imageData VS.! (start + i)
      | otherwise = imageData VS.! (start + i) - imageData VS.! (start + i - 3)
    counts = map (fromIntegral . LB.length) strips
    offsets = scanl (+) 8 $ init counts
    stripsEnd = 8 + sum counts
    padding = if odd stripsEnd then BB.word8 0 else mempty
    bitsAt = stripsEnd + if odd stripsEnd then 1 else 0
    offsetsAt = bitsAt + 6
    countsAt = offsetsAt + 4 * fromIntegral (length counts)
    ifdAt = countsAt + 4 * fromIntegral (length counts)
    header = BB.string7 "II" <> BB.word16LE 42 <> BB.word32LE ifdAt
    short tag value = BB.word16LE tag <> BB.word16LE 3 <> BB.word32LE 1 <> BB.word16LE value <> BB.word16LE 0
    long tag count value = BB.word16LE tag <> BB.word16LE 4 <> BB.word32LE count <> BB.word32LE value
    ifd =
      BB.word16LE 11
        <> long 256 1 (fromIntegral w)
        <> long 257 1 (fromIntegral h)
        <> (BB.word16LE 258 <> BB.word16LE 3 <> BB.word32LE 3 <> BB.word32LE bitsAt)
        <> short 259 8
        <> short 262 2
        <> long 273 (fromIntegral $ length counts) offsetsAt
        <> short 277 3
        <> long 278 1 (fromIntegral rowsPerStrip)
        <> long 279 (fromIntegral $ length counts) countsAt
        <> short 284 1
        <> short 317 2
        <> BB.word32LE 0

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
