{-# LANGUAGE BlockArguments #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}

module Main where

import Codec.Picture (DynamicImage, Image (..), Pixel8, PixelRGB8 (..), PixelRGBA8 (..), convertRGB8, generateImage)
import Codec.Picture.JPEGTurbo (JpegHeader (..), encodeRGB, readJpegHeader)
import Codec.Picture.Jpg (encodeJpegAtQuality)
import Codec.Picture.Png (encodePng)
import qualified Codec.Picture.STBIR as STBIR
import Codec.Picture.Types (convertImage)
import Control.Monad (forM, replicateM, replicateM_, unless, when)
import Control.Monad.Except (ExceptT (..), runExceptT)
import Data.Bits (shiftR, xor, (.&.))
import qualified Data.ByteString as B
import qualified Data.ByteString.Base64 as B64
import qualified Data.ByteString.Base64.Lazy as LB64
import qualified Data.ByteString.Lazy as LB
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.List (intercalate, sort)
import qualified Data.Vector.Storable as VS
import Foreign (Ptr, Word32, Word64, Word8, alloca, allocaArray, allocaBytes, castPtr, free, nullPtr, peek, peekArray, peekByteOff)
import Foreign.C (CInt (..), CLong, CSize (..), CString, peekCString, withCString)
import GHC.Clock (getMonotonicTime)
import Simplex.Chat.Image (ColourProfile, decodeResizable, imageFormat, resizeImage, resizeImageDataUri, scaleRGB8, sharpen, triedWidths)
import Simplex.Chat.Mobile.File (cChatImageClose, cChatImageNextFrame, cChatImageOpen, cChatPrepareImage)
import Simplex.Chat.Picture (Input (..), PrepareFormat (..), PrepareOutput (..), pickedLimits, prepareOne)
import System.Directory (createDirectoryIfMissing, getFileSize, getTemporaryDirectory, listDirectory)
import System.Environment (getArgs, getExecutablePath)
import System.FilePath (takeBaseName, (</>))
import System.Info (arch, os)
import System.Process (readProcess)
import Text.Printf (printf)

foreign import ccall unsafe "getrusage" c_getrusage :: CInt -> Ptr Word8 -> IO CInt

data Workload = Workload {picture :: String, file :: FilePath}

main :: IO ()
main =
  getArgs >>= \case
    ["--memory", variant, path] -> peakAfter variant path >>= print
    ["--quality", corpus, out] -> quality corpus out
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
  partRows <- parts "tests/fixtures/preview-issue1.png"
  stepRows <- steps dir "tests/fixtures/preview-issue1.png"
  let extra =
        ["", "| Part of preview-issue1 | Master's | Branch's | Branch / master | Master's search widths | Master's output | Branch's output |", "|---|---|---|---|---|---|---|"]
          <> partRows
          <> ["", "| One preview step of preview-issue1, 920 x 460, quality 20 | Master's | Branch's | Branch / master |", "|---|---|---|---|"]
          <> stepRows
  appendFile report $ unlines extra
  putStr $ unlines extra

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
  where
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
  fileBytes <- masterFile path
  preview <- masterPreview path
  pure $ fromIntegral $ LB.length (LB64.encode fileBytes) + LB.length preview

masterFile :: FilePath -> IO LB.ByteString
masterFile path = masterResize path $ \img -> resizeImage (imageFormat img) 261120 img

masterPreview :: FilePath -> IO LB.ByteString
masterPreview path = masterResize path $ resizeImageDataUri 14000

masterResize :: FilePath -> (DynamicImage -> ColourProfile -> IO (Either String LB.ByteString)) -> IO LB.ByteString
masterResize path resize = runExceptT (ExceptT . uncurry resize =<< ExceptT (decodeResizable =<< B.readFile path)) >>= either (fail . ((path <> ": ") <>)) pure

parts :: FilePath -> IO [String]
parts path = forM [("preview" :: String, masterPreview, PrepareDataUri 14000), ("file", masterFile, PrepareFile PrepareAuto 261120)] \(part, master, output) -> do
  let branch = prepareOne pickedLimits (InputFile path) False output >>= either (fail . ((path <> ": ") <>)) pure
  replicateM_ warmups $ master path >> branch
  times <- replicateM rounds $ (,) <$> timed (fromIntegral . LB.length <$> master path) <*> timed (B.length <$> branch)
  writeIORef triedWidths []
  m <- LB.toStrict <$> master path
  widths <- reverse <$> readIORef triedWidths
  masterSize <- outputSize m
  branchSize <- outputSize =<< branch
  pure $ printf "| %s | %s | %s | %.2f | %s | %s | %s |" part (spread $ map fst times) (spread $ map snd times) (median (map snd times) / median (map fst times)) (show widths) masterSize branchSize

steps :: FilePath -> FilePath -> IO [String]
steps dir path = do
  bytes <- B.readFile path
  rgb <- either fail (pure . convertRGB8 . fst) =<< decodeResizable bytes
  let catmullRom = STBIR.resize STBIR.defaultOptions {STBIR.filterHorizontal = STBIR.FILTER_CATMULLROM, STBIR.filterVertical = STBIR.FILTER_CATMULLROM} 920 460
  source <- newIORef rgb
  resizedRef <- newIORef $! catmullRom rgb
  scaledRef <- newIORef $! scaleRGB8 rgb (920, 460)
  let masterResized = VS.length . imageData . catmullRom <$> readIORef source
      masterSharpened = VS.length . sharpen 3 (920, 460) . imageData <$> readIORef resizedRef
      masterEncoded = B.length <$> (encodeRGB 20 Nothing =<< readIORef scaledRef)
      branchCall part repeats = B.useAsCStringLen bytes \(p, n) -> alloca \elapsed -> allocaBytes 256 \text -> do
        status <- sandboxBench (castPtr p) (fromIntegral n) part 920 460 20 repeats elapsed text
        ns <- peek elapsed
        message <- peekCString text
        pure (status, fromIntegral ns / 1e6 :: Double, message)
      branchPart part = do
        (s1, once, e1) <- branchCall part 1
        (s11, eleven, e11) <- branchCall part 11
        when (s1 /= 0 || s11 /= 0) $ fail $ path <> ": sandbox_bench " <> show (s1, e1, s11, e11)
        pure $ (eleven - once) / 10
      tinyPath = dir </> "tiny.png"
  searches@((_, branchWidths) : _) <- replicateM rounds do
    (_, searchMs, widths) <- branchCall 3 1
    (_, baseMs, _) <- branchCall 4 0
    pure (searchMs - baseMs, widths)
  replicateM_ warmups $ masterResized >> masterSharpened >> masterEncoded >> branchPart 0
  resizes <- replicateM rounds $ (,) <$> timed masterResized <*> branchPart 0
  sharpens <- replicateM rounds $ (,) <$> timed masterSharpened <*> branchPart 1
  encodes <- replicateM rounds $ (,) <$> timed masterEncoded <*> branchPart 2
  B.writeFile tinyPath $ LB.toStrict $ encodePng $ generateImage (\x y -> PixelRGB8 (fromIntegral $ x * 16) (fromIntegral $ y * 16) 128) 16 16
  replicateM_ warmups $ masterSend tinyPath >> branchSend tinyPath
  tinies <- replicateM rounds $ (,) <$> timed (masterSend tinyPath) <*> timed (branchSend tinyPath)
  pure
    [ stepRow "resize 1200 x 600 to 920 x 460" resizes,
      stepRow "sharpen" sharpens,
      stepRow "JPEG encode" encodes,
      stepRow "send of a 16 x 16 PNG with its preview" tinies,
      printf "| branch's preview search alone in one sandbox call; width:data URI length per step | | %s; %s | |" (spread $ map fst searches) branchWidths
    ]
  where
    stepRow :: String -> [(Double, Double)] -> String
    stepRow label pairs = printf "| %s | %s | %s | %.2f |" label (spread $ map fst pairs) (spread $ map snd pairs) (median (map snd pairs) / median (map fst pairs))

foreign import ccall safe "sandbox_bench" sandboxBench :: Ptr Word8 -> CSize -> Word32 -> Word32 -> Word32 -> Word32 -> Word32 -> Ptr Word64 -> CString -> IO CInt

outputSize :: B.ByteString -> IO String
outputSize bytes = case encoded of
  Left e -> pure e
  Right jpeg ->
    readJpegHeader jpeg >>= \case
      Right JpegHeader {jpegWidth, jpegHeight} -> pure $ printf "%d x %d, %d B" jpegWidth jpegHeight (B.length bytes)
      Left e -> pure e
  where
    encoded
      | "data:image/" `B.isPrefixOf` bytes = B64.decode $ B.drop 1 $ snd $ B.breakSubstring "," bytes
      | otherwise = Right bytes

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
