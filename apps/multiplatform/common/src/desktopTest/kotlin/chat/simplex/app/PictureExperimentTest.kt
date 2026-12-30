package chat.simplex.app

import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asComposeImageBitmap
import androidx.compose.ui.graphics.asSkiaBitmap
import androidx.compose.ui.graphics.colorspace.ColorSpaces
import androidx.compose.ui.graphics.toComposeImageBitmap
import chat.simplex.common.platform.chatImageNextFramePixels
import chat.simplex.common.platform.initHS
import chat.simplex.common.views.helpers.MAX_IMAGE_SIZE
import org.jetbrains.skia.Bitmap
import org.jetbrains.skia.Codec
import org.jetbrains.skia.ColorAlphaType
import org.jetbrains.skia.ColorType
import org.jetbrains.skia.Data
import org.jetbrains.skia.EncodedImageFormat
import org.jetbrains.skia.Image
import org.jetbrains.skia.ImageInfo
import org.junit.Assume.assumeTrue
import java.awt.EventQueue
import java.awt.image.BufferedImage
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.util.Base64
import javax.imageio.ImageIO
import javax.imageio.ImageReader
import javax.imageio.stream.ImageInputStream
import kotlin.test.Test

private const val MAX_IMAGE_DIMENSION = 4320
private const val MAX_THUMBNAIL_DIMENSION = 1000
private const val MAX_SOURCE_IMAGE_DIMENSION = 16384
private const val MAX_DECODED_PIXELS = MAX_IMAGE_DIMENSION * MAX_IMAGE_DIMENSION
private const val MAX_ANIMATED_RASTER_BYTES: Long = 1920L * 1920 * 4
private const val MAX_ANIMATED_SIDE = 4096
private const val MAX_ANIMATED_FILE_SIZE = 32 * 1024 * 1024
private const val MAX_ANIMATED_FRAMES = 10_000
private const val MAX_UNSPECIFIED_FRAME_DURATION_MS = 10
private const val DEFAULT_FRAME_DURATION_MS = 100L
private const val MIN_FRAME_DURATION_MS = 20L
private const val MAX_FRAME_DECODE_MS = 100L
private const val SLOW_FRAME_COST = 2
private const val MAX_SLOW_FRAME_DEBT = 4
private const val NO_PRIOR_FRAME = -1
private const val MAX_REBUILT_FRAMES = 64
private val receivedImageFormats = setOf("png", "jpeg", "gif")

class PictureExperimentTest {
  @Test
  fun experiment() {
    val parameters = ExperimentParameters.parse { System.getenv("PICTURE_EXPERIMENT_${it.uppercase()}") }
    assumeTrue("PICTURE_EXPERIMENT_OUT is not set", parameters != null)
    val libs = requireNotNull(System.getenv("PICTURE_SANDBOX_LIBS")) { "PICTURE_SANDBOX_LIBS names no directory of the core library" }
    System.load(File(libs, System.mapLibraryName("app-lib")).absolutePath)
    initHS()
    PictureExperiment(DesktopExperiment(), parameters!!, File(parameters.out.absoluteFile.parentFile, EXPERIMENT_SOURCES_DIR)).run()
  }
}

private class DesktopExperiment : ExperimentPlatform {
  private val apple = System.getProperty("os.name").orEmpty().startsWith("Mac")

  override val device: String = "${System.getProperty("os.name")} ${System.getProperty("os.arch")}"

  override val clock = "System.nanoTime, CLOCK_MONOTONIC on Linux"

  override fun nanos(): Long = System.nanoTime()

  override fun <T> onMain(work: () -> T): T {
    var result: Result<T>? = null
    EventQueue.invokeAndWait { result = runCatching(work) }
    return result!!.getOrThrow()
  }

  override fun thermal(): ThermalState? = null

  override fun deviceLines(): List<Pair<String, String>> = listOfNotNull(
    "model" to cpuModel(),
    "os" to "${System.getProperty("os.name")} ${System.getProperty("os.version")} ${System.getProperty("os.arch")}",
    "build" to "${System.getProperty("java.vm.name")} ${System.getProperty("java.runtime.version")}",
    if (apple) "apple_performance_levels" to listOf("hw.nperflevels", "hw.perflevel0.logicalcpu", "hw.perflevel1.logicalcpu").joinToString(",") { "$it=${sysctl(it)}" } else null,
    "process" to "Gradle's test JVM",
    "main_thread" to "the AWT event dispatch thread, by EventQueue.invokeAndWait for each operation",
    "master_send" to "chat_bench_master_resize_image_file_uri(path, 14000), then chat_bench_master_resize_image_file(path, 261120, -1) decoded from base64, " +
      "as master's processPickedMedia and desktopSaveImageInTmp; WebP: none, as master's desktop app sends no WebP as a picture",
    "master_row" to "the file read, by readCryptoFile when encrypted, isImageFile and decodeBoundedImage(data, 1000), as master's getLoadedImage without its cache; WebP: none, as ImageIO has no WebP reader",
    "master_full" to "the file read, by readCryptoFile when encrypted, and decodeBoundedImage(data, 4320), as master's getBitmapFromByteArray; WebP: none",
    "master_preview" to "base64ToBitmap of master without its cache, its image stream closed",
    "master_anim" to "the file read, by readCryptoFile when encrypted, as master's getLoadedImage, then openAnimation and the frames of playFrames of master's AnimatedImage.desktop.kt, " +
      "each frame read at the start plus the frame delays of the frames before it; animated WebP: none",
    "sandbox_show" to "nativeChatImageOpen, with the file's key and nonce when encrypted, in a box of master's size, chatImageNextFramePixels into an ImageBitmap of the size it reports, nativeChatImageClose; " +
      "an animation's frames each at the start plus the durations that chatImageNextFramePixels returned for the frames before it, by the app's frameDuration",
    "sandbox_send" to "nativeChatPrepareImage(path, -1, picked, the picture within 261120 bytes as auto, the preview within 14000), the JSON and the picture's base64 decoded",
    "sources" to "encoded by Skia of Compose Desktop"
  )

  override fun observedLines(): List<Pair<String, String>> = emptyList()

  override fun encodeStill(format: StillFormat, width: Int, height: Int, alpha: Boolean, row: (Int, IntArray) -> Unit): ByteArray {
    val pixels = ByteArray(width * height * 4)
    val line = IntArray(width)
    for (y in 0 until height) {
      row(y, line)
      var offset = y * width * 4
      for (argb in line) {
        pixels[offset] = argb.toByte()
        pixels[offset + 1] = (argb shr 8).toByte()
        pixels[offset + 2] = (argb shr 16).toByte()
        pixels[offset + 3] = (argb ushr 24).toByte()
        offset += 4
      }
    }
    val image = Image.makeRaster(ImageInfo(width, height, ColorType.BGRA_8888, if (alpha) ColorAlphaType.UNPREMUL else ColorAlphaType.OPAQUE), pixels, width * 4)
    try {
      val data = image.encodeToData(encodedFormat(format), format.quality) ?: throw IOException("Skia encoded no ${format.id}")
      try {
        return data.bytes
      } finally {
        data.close()
      }
    } finally {
      image.close()
    }
  }

  override fun masterSize(operation: ExperimentOperation, source: ExperimentSource): Pair<Int, Int> = when (operation) {
    ExperimentOperation.Row -> subsampled(source, imageSampleSize(source.width, source.height, MAX_THUMBNAIL_DIMENSION))
    ExperimentOperation.Full -> subsampled(source, imageSampleSize(source.width, source.height, MAX_IMAGE_DIMENSION))
    else -> source.width to source.height
  }

  override fun masterSide(operation: ExperimentOperation, source: ExperimentSource): (() -> ExperimentOutcome)? =
    if (source.format == StillFormat.Webp.id) null else when (operation) {
      ExperimentOperation.Send -> ({ sendPicked(source.input) })
      ExperimentOperation.Row -> ({ loadedImage(source) })
      ExperimentOperation.Full -> ({ shown(decodeBoundedImage(source.readFile(), MAX_IMAGE_DIMENSION)) })
      ExperimentOperation.Preview -> ({ base64ToBitmap(source.input)?.let { shown(it) } ?: ExperimentOutcome.Failed("base64ToBitmap refused the preview") })
      ExperimentOperation.Anim -> ({ playedAnimation(source.readFile()) })
    }

  override fun sandboxFrames(image: Long, info: IntArray, frames: Int): ExperimentOutcome {
    val bitmap = ImageBitmap(info[1], info[2], hasAlpha = info[5] != 0, colorSpace = if (info[6] == 1) ColorSpaces.DisplayP3 else ColorSpaces.Srgb).asSkiaBitmap()
    val pacing = PacedFrames()
    repeat(frames) {
      pacing.await()
      val pixels = bitmap.peekPixels() ?: return ExperimentOutcome.Failed("the frame's bitmap has no pixels", bitmap::close)
      val status = try {
        chatImageNextFramePixels(image, pixels.addr, pixels.rowBytes, bitmap.height, if (bitmap.imageInfo.colorType == ColorType.BGRA_8888) 1 else 0)
      } finally {
        pixels.close()
        bitmap.notifyPixelsChanged()
      }
      if (status < 0) return ExperimentOutcome.Failed("chatImageNextFramePixels returned $status", bitmap::close)
      pacing.shown(sandboxFrameDuration(status))
    }
    return ExperimentOutcome.Shown(bitmap.width, bitmap.height, bitmap.width * bitmap.height * 4L * frames, bitmap::close)
  }

  override fun stream(lines: List<String>) = lines.forEach { println(it) }
}

private fun sendPicked(path: String): ExperimentOutcome {
  val preview = resizeImageFileToStrSize(path, EXPERIMENT_PREVIEW_MAX_SIZE) ?: return ExperimentOutcome.Failed("master's pipeline made no preview")
  val picture = resizeImageFileToDataSize(path, MAX_IMAGE_SIZE) ?: return ExperimentOutcome.Failed("master's pipeline made no picture")
  return ExperimentOutcome.Sent(picture, preview) {}
}

private fun loadedImage(source: ExperimentSource): ExperimentOutcome {
  val data = source.readFile()
  if (!isImageFile(data)) return ExperimentOutcome.Failed("isImageFile refused the file")
  return shown(decodeBoundedImage(data, MAX_THUMBNAIL_DIMENSION))
}

private fun shown(image: ImageBitmap): ExperimentOutcome = ExperimentOutcome.Shown(image.width, image.height, image.width * image.height * 4L, image.asSkiaBitmap()::close)

private fun subsampled(source: ExperimentSource, sampleSize: Int): Pair<Int, Int> =
  (source.width + sampleSize - 1) / sampleSize to (source.height + sampleSize - 1) / sampleSize

private fun encodedFormat(format: StillFormat): EncodedImageFormat = when (format) {
  StillFormat.Jpeg -> EncodedImageFormat.JPEG
  StillFormat.Png -> EncodedImageFormat.PNG
  StillFormat.Webp -> EncodedImageFormat.WEBP
}

private fun cpuModel(): String =
  try {
    val cpuinfo = File("/proc/cpuinfo")
    if (cpuinfo.exists()) cpuinfo.readLines().firstOrNull { it.startsWith("model name") }?.substringAfter(':')?.trim().orEmpty()
    else sysctl("machdep.cpu.brand_string")
  } catch (e: Exception) {
    "unreadable: $e"
  }

private fun sysctl(name: String): String =
  try {
    ProcessBuilder("sysctl", "-n", name).start().inputStream.bufferedReader().use { it.readText().trim() }
  } catch (e: Exception) {
    "unreadable: $e"
  }

private fun receivedImageReader(stream: ImageInputStream): ImageReader =
  ImageIO.getImageReaders(stream).asSequence().firstOrNull { it.formatName.lowercase() in receivedImageFormats }
    ?: throw IOException("Unsupported image format")

private fun base64ToBitmap(base64ImageString: String): ImageBitmap? {
  val imageString = base64ImageString
    .removePrefix("data:image/png;base64,")
    .removePrefix("data:image/jpg;base64,")
  val bytes = Base64.getMimeDecoder().decode(imageString)
  ImageIO.createImageInputStream(ByteArrayInputStream(bytes)).use { stream ->
    val reader = receivedImageReader(stream)
    reader.setInput(stream)
    val width = reader.getWidth(0)
    val height = reader.getHeight(0)
    if (width <= 0 || height <= 0 || width > MAX_IMAGE_DIMENSION || height > MAX_IMAGE_DIMENSION || height > width * 256) {
      reader.dispose()
      return null
    }
    val image = reader.read(0)
    reader.dispose()
    return image.toComposeImageBitmap()
  }
}

private fun decodeBoundedImage(data: ByteArray, maxDimension: Int): ImageBitmap =
  decodeBoundedBufferedImage(data, maxDimension).toComposeImageBitmap()

private fun decodeBoundedBufferedImage(data: ByteArray, maxDimension: Int): BufferedImage {
  val stream = ImageIO.createImageInputStream(ByteArrayInputStream(data))
    ?: throw IOException("Unsupported image format")
  stream.use {
    val reader = receivedImageReader(it)
    try {
      reader.input = it
      val width = reader.getWidth(0)
      val height = reader.getHeight(0)
      if (!sourceDimensionsWithinLimits(width, height)) throw IOException("Image dimensions exceed limit")
      val sampleSize = imageSampleSize(width, height, maxDimension)
      val param = reader.defaultReadParam.apply {
        if (sampleSize > 1) setSourceSubsampling(sampleSize, sampleSize, 0, 0)
      }
      return reader.read(0, param) ?: throw IOException("Unable to decode image")
    } finally {
      reader.dispose()
    }
  }
}

private fun sourceDimensionsWithinLimits(width: Int, height: Int): Boolean =
  width in 1..MAX_SOURCE_IMAGE_DIMENSION && height in 1..MAX_SOURCE_IMAGE_DIMENSION

private fun imageSampleSize(width: Int, height: Int, maxDimension: Int): Int {
  var sampleSize = 1
  if (height > maxDimension || width > maxDimension) {
    val halfHeight = height / 2
    val halfWidth = width / 2
    while (halfHeight / sampleSize >= maxDimension && halfWidth / sampleSize >= maxDimension) {
      sampleSize *= 2
    }
  }
  while ((width / sampleSize) * (height / sampleSize) > MAX_DECODED_PIXELS) {
    sampleSize *= 2
  }
  return sampleSize
}

private class Animation(val codec: Codec, val priorFrames: IntArray, val frameDelays: LongArray)

private fun playedAnimation(data: ByteArray): ExperimentOutcome {
  val animation = openAnimation(data) ?: return ExperimentOutcome.Failed("openAnimation refused the file")
  try {
    val codec = animation.codec
    val bitmap = Bitmap()
    if (!bitmap.allocPixels(codec.imageInfo.withColorAlphaType(ColorAlphaType.PREMUL))) return ExperimentOutcome.Failed("allocPixels refused the frame", bitmap::close)
    val pacing = PacedFrames()
    var debt = 0
    for (i in animation.priorFrames.indices) {
      pacing.await()
      val startedDecoding = System.nanoTime()
      codec.readPixels(bitmap, i, animation.priorFrames[i])
      val decodedIn = System.nanoTime() - startedDecoding
      debt = slowFrameDebt(debt, decodedIn > MAX_FRAME_DECODE_MS * 1_000_000)
      bitmap.asComposeImageBitmap()
      if (debt >= MAX_SLOW_FRAME_DEBT) return ExperimentOutcome.Failed("playFrames stops at frame $i as too expensive to decode", bitmap::close)
      pacing.shown(animation.frameDelays[i])
    }
    return ExperimentOutcome.Shown(bitmap.width, bitmap.height, bitmap.width * bitmap.height * 4L * animation.priorFrames.size, bitmap::close)
  } finally {
    animation.codec.close()
  }
}

private fun openAnimation(data: ByteArray): Animation? {
  if (!looksAnimatable(data) || !fileSizeWithinBounds(data.size)) return null
  val encoded = Data.makeFromBytes(data)
  val codec = try {
    Codec.makeFromData(encoded)
  } finally {
    encoded.close()
  }
  return boundedAnimation(codec) ?: null.also { codec.close() }
}

private fun boundedAnimation(codec: Codec): Animation? {
  val info = codec.imageInfo
  if (!rasterWithinBounds(info.width, info.height, info.bytesPerPixel)) return null
  val frameCount = codec.frameCount
  if (!frameCountWithinBounds(frameCount)) return null
  val requiredFrames = IntArray(frameCount)
  val frameDelays = LongArray(frameCount)
  for (i in 0 until frameCount) {
    val frameInfo = codec.getFrameInfo(i)
    requiredFrames[i] = frameInfo.requiredFrame
    frameDelays[i] = frameDuration(frameInfo.duration)
  }
  if (!rebuiltFramesWithinBounds(requiredFrames)) return null
  return Animation(codec, IntArray(frameCount) { priorFrame(it, requiredFrames[it]) }, frameDelays)
}

private fun looksAnimatable(data: ByteArray): Boolean =
  data.startsWith("GIF8") || (data.startsWith("RIFF") && data.startsWith("WEBP", offset = 8))

private fun ByteArray.startsWith(ascii: String, offset: Int = 0): Boolean {
  if (size < offset + ascii.length) return false
  return ascii.indices.all { this[offset + it] == ascii[it].code.toByte() }
}

private fun rasterWithinBounds(width: Int, height: Int, bytesPerPixel: Int): Boolean {
  if (width !in 1..MAX_ANIMATED_SIDE || height !in 1..MAX_ANIMATED_SIDE) return false
  if (bytesPerPixel < 1) return false
  return width.toLong() * height * bytesPerPixel <= MAX_ANIMATED_RASTER_BYTES
}

private fun fileSizeWithinBounds(size: Int): Boolean = size <= MAX_ANIMATED_FILE_SIZE

private fun frameCountWithinBounds(frameCount: Int): Boolean = frameCount in 2..MAX_ANIMATED_FRAMES

private fun priorFrame(index: Int, requiredFrame: Int): Int =
  if (requiredFrame == index - 1) index - 1 else NO_PRIOR_FRAME

private fun rebuiltFramesWithinBounds(requiredFrames: IntArray): Boolean {
  val chain = IntArray(requiredFrames.size)
  requiredFrames.forEachIndexed { index, required ->
    val continues = required in 0 until index
    chain[index] = if (continues) chain[required] + 1 else 1
    if (continues && priorFrame(index, required) == NO_PRIOR_FRAME && chain[required] > MAX_REBUILT_FRAMES) return false
  }
  return true
}

private fun slowFrameDebt(debt: Int, tooSlow: Boolean): Int =
  (debt + if (tooSlow) SLOW_FRAME_COST else -1).coerceAtLeast(0)

private fun frameDuration(declaredMs: Int): Long =
  if (declaredMs <= MAX_UNSPECIFIED_FRAME_DURATION_MS) DEFAULT_FRAME_DURATION_MS
  else declaredMs.toLong().coerceAtLeast(MIN_FRAME_DURATION_MS)
