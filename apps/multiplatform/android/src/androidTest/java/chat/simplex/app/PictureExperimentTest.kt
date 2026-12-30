package chat.simplex.app

import android.app.ActivityManager
import android.app.Instrumentation
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ImageDecoder
import android.graphics.drawable.AnimatedImageDrawable
import android.graphics.drawable.Drawable
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.os.SystemClock
import android.system.Os
import android.system.OsConstants
import android.util.Base64
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.colorspace.ColorSpaces
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import chat.simplex.common.platform.chatBenchMasterResizeImage
import chat.simplex.common.platform.chatBenchMasterResizeImageUri
import chat.simplex.common.platform.chatController
import chat.simplex.common.platform.chatImageNextFrameBitmap
import chat.simplex.common.platform.chatModel
import chat.simplex.common.platform.toDirectBuffer
import chat.simplex.common.views.helpers.MAX_IMAGE_SIZE
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.roundToInt

private const val MAX_IMAGE_DIMENSION = 4320
private const val MAX_SOURCE_IMAGE_DIMENSION = 16384
private const val MAX_DECODED_PIXELS = MAX_IMAGE_DIMENSION * MAX_IMAGE_DIMENSION
private const val ANIMATION_DEADLINE_MILLIS = 60_000L
private const val CHAT_CONTROLLER_WAIT_MILLIS = 120_000L
private val EXIF_MIME_TYPES = setOf("image/jpeg", "image/webp", "image/heic", "image/heif")

@RunWith(AndroidJUnit4::class)
class PictureExperimentTest {
  @Test
  fun experiment() {
    val arguments = InstrumentationRegistry.getArguments()
    val parameters = ExperimentParameters.parse { arguments.getString(it) }
    assumeTrue("the out argument is not set", parameters != null)
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    if (parameters!!.memory != null) Os.prctl(OsConstants.PR_SET_DUMPABLE, 1, 0, 0, 0)
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      scenario.onActivity {
        it.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= 27) {
          it.setShowWhenLocked(true)
          it.setTurnScreenOn(true)
        }
      }
      val controllerWaitMillis = awaitChatController()
      PictureExperiment(AndroidExperiment(instrumentation, controllerWaitMillis), parameters, File(instrumentation.targetContext.cacheDir, EXPERIMENT_SOURCES_DIR)).run()
    }
  }

  private fun awaitChatController(): Long {
    val start = SystemClock.elapsedRealtime()
    while (chatModel.ctrlInitInProgress.value || !chatController.hasChatCtrl()) {
      val waited = SystemClock.elapsedRealtime() - start
      check(waited < CHAT_CONTROLLER_WAIT_MILLIS) { "the app's chat controller did not start within $CHAT_CONTROLLER_WAIT_MILLIS ms: ${chatModel.chatDbStatus.value}" }
      Thread.sleep(100)
    }
    return SystemClock.elapsedRealtime() - start
  }
}

private class AndroidExperiment(private val instrumentation: Instrumentation, private val controllerWaitMillis: Long) : ExperimentPlatform {
  private val context = instrumentation.targetContext
  private val power = context.getSystemService(PowerManager::class.java)
  private val sendBitmapConfigs = ConcurrentHashMap.newKeySet<String>()

  override val device: String = Build.MODEL

  override val clock = "CLOCK_BOOTTIME, SystemClock.elapsedRealtimeNanos"

  override fun nanos(): Long = SystemClock.elapsedRealtimeNanos()

  override fun <T> onMain(work: () -> T): T {
    var result: Result<T>? = null
    instrumentation.runOnMainSync { result = runCatching(work) }
    return result!!.getOrThrow()
  }

  override fun thermal(): ThermalState = ThermalState(
    if (Build.VERSION.SDK_INT >= 29) power.currentThermalStatus else -1,
    if (Build.VERSION.SDK_INT >= 30) power.getThermalHeadroom(0) else Float.NaN
  )

  override fun deviceLines(): List<Pair<String, String>> = listOf(
    "model" to "${Build.MANUFACTURER} ${Build.MODEL}, ${Build.DEVICE}",
    "soc" to if (Build.VERSION.SDK_INT >= 31) "${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}" else "",
    "os" to "Android ${Build.VERSION.RELEASE}, API ${Build.VERSION.SDK_INT}",
    "build" to Build.FINGERPRINT,
    "app" to "${context.packageName} ${context.packageManager.getPackageInfo(context.packageName, 0).versionName}",
    "abis" to Build.SUPPORTED_ABIS.joinToString(","),
    "memory_class_mb" to (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).memoryClass.toString(),
    "cpuset" to procText("/proc/self/cpuset"),
    "interactive" to power.isInteractive.toString(),
    "dumpable" to Os.prctl(OsConstants.PR_GET_DUMPABLE, 0, 0, 0, 0).toString(),
    "process" to "the app's process under instrumentation, with ComponentActivity resumed and shown when locked, and the screen kept on",
    "app_controller" to "the runner started after the app's own chat controller had started, awaited for $controllerWaitMillis ms",
    "main_thread" to "the app's main thread, by Instrumentation.runOnMainSync for each operation",
    "master_send" to "chat_bench_master_resize_image_file_uri(path, 14000), then chat_bench_master_resize_image_file(path, 261120, -1) decoded from base64; " +
      "for an output either returns empty, as for WebP: ImageDecoder.decodeBitmap of the file, Bitmap.compress at 85, PNG when the bitmap has alpha, " +
      "then chat_bench_master_resize_image_uri or chat_bench_master_resize_image, as master's processPickedMedia and saveImage; " +
      "without the ImageDecoder.decodeDrawable of each picked picture that master's processPickedMedia makes before these calls; " +
      "master's app passes chat_resize_image_fd_uri and chat_resize_image_fd a descriptor that it opens by the content resolver, " +
      "while the runner passes the file's path on both sides",
    "master_row" to "the file read, by readCryptoFile when encrypted, isImageFile and decodeSampledBitmapFromByteArray(data, 1000, 1000), as master's getLoadedImage without its caches",
    "master_full" to "the file read, by readCryptoFile when encrypted, boundedImageSize, then the steps of coil 2.6.0's BitmapFactoryDecoder: a copy of the bytes, a bounds pass, " +
      "the EXIF orientation of JPEG and WebP read by android.media.ExifInterface, decodeStream; ARGB_8888 in place of HARDWARE, so without the GPU upload",
    "master_preview" to "base64ToBitmap of master without its cache",
    "master_anim" to "the file read, by readCryptoFile when encrypted, ImageDecoder.decodeDrawable with the software allocator, as coil 2.6.0's ImageDecoderDecoder without the GPU upload, " +
      "the AnimatedImageDrawable played once on a software canvas by the condition's thread, which decodes each frame in draw at the time the drawable schedules it",
    "sandbox_show" to "nativeChatImageOpen, with the file's key and nonce when encrypted, in a box of master's size, chatImageNextFrameBitmap into an ImageBitmap of the size it reports, nativeChatImageClose; " +
      "an animation's frames each at the start plus the durations that chatImageNextFrameBitmap returned for the frames before it, by the app's frameDuration",
    "sandbox_send" to "nativeChatPrepareImage(path, -1, picked, the picture within 261120 bytes as auto, the preview within 14000), the JSON and the picture's base64 decoded"
  )

  override fun observedLines(): List<Pair<String, String>> =
    if (sendBitmapConfigs.isEmpty()) emptyList() else listOf("master_send_bitmaps" to sendBitmapConfigs.sorted().joinToString(","))

  override fun encodeStill(format: StillFormat, width: Int, height: Int, alpha: Boolean, row: (Int, IntArray) -> Unit): ByteArray {
    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888, alpha)
    val pixels = IntArray(width)
    for (y in 0 until height) {
      row(y, pixels)
      bitmap.setPixels(pixels, 0, width, 0, y, width, 1)
    }
    val out = ByteArrayOutputStream()
    check(bitmap.compress(compressFormat(format), format.quality, out)) { "Bitmap.compress refused ${format.id}" }
    bitmap.recycle()
    return out.toByteArray()
  }

  override fun masterSize(operation: ExperimentOperation, source: ExperimentSource): Pair<Int, Int> {
    val bounds = BitmapFactory.Options().apply {
      outWidth = source.width
      outHeight = source.height
    }
    return when (operation) {
      ExperimentOperation.Row -> calculateInSampleSize(bounds, 1000, 1000).let { sampled(source.width, it, source.format) to sampled(source.height, it, source.format) }
      ExperimentOperation.Full -> calculateInSampleSize(bounds, MAX_IMAGE_DIMENSION, MAX_IMAGE_DIMENSION).let { source.width / it to source.height / it }
      else -> source.width to source.height
    }
  }

  override fun masterSide(operation: ExperimentOperation, source: ExperimentSource): (() -> ExperimentOutcome)? = when (operation) {
    ExperimentOperation.Send -> ({ sendPicked(source.file) })
    ExperimentOperation.Row -> ({ loadedImage(source) })
    ExperimentOperation.Full -> ({ fullScreenImage(source) })
    ExperimentOperation.Preview -> ({ base64ToBitmap(source.input)?.let { shown(it) } ?: ExperimentOutcome.Failed("base64ToBitmap refused the preview") })
    ExperimentOperation.Anim -> ({ playedAnimation(source) })
  }

  override fun sandboxFrames(image: Long, info: IntArray, frames: Int): ExperimentOutcome {
    val bitmap = ImageBitmap(info[1], info[2], hasAlpha = info[5] != 0, colorSpace = if (info[6] == 1) ColorSpaces.DisplayP3 else ColorSpaces.Srgb).asAndroidBitmap()
    val pacing = PacedFrames()
    repeat(frames) {
      pacing.await()
      val status = chatImageNextFrameBitmap(image, bitmap)
      if (status < 0) return ExperimentOutcome.Failed("chatImageNextFrameBitmap returned $status", bitmap::recycle)
      pacing.shown(sandboxFrameDuration(status))
    }
    return ExperimentOutcome.Shown(bitmap.width, bitmap.height, bitmap.byteCount.toLong() * frames, bitmap::recycle)
  }

  override fun stream(lines: List<String>) {
    instrumentation.sendStatus(0, Bundle().apply { putString(Instrumentation.REPORT_KEY_STREAMRESULT, lines.joinToString("\n", prefix = "\n", postfix = "\n")) })
  }

  private fun sendPicked(file: File): ExperimentOutcome {
    val uri = Uri.fromFile(file)
    val decoded = ArrayList<ImageBitmap>()
    val preview = resizeImageFileToStrSize(file.absolutePath, EXPERIMENT_PREVIEW_MAX_SIZE) ?: getBitmapFromUri(uri)?.also(decoded::add)?.let { resizeImageToStrSize(it, EXPERIMENT_PREVIEW_MAX_SIZE) }
    val picture = resizeImageFileToDataSize(file.absolutePath, MAX_IMAGE_SIZE) ?: getBitmapFromUri(uri)?.also(decoded::add)?.let { resizeImageToDataSize(it, it.hasAlpha, MAX_IMAGE_SIZE) }
    val free = { decoded.forEach { it.asAndroidBitmap().recycle() } }
    return when {
      preview == null -> ExperimentOutcome.Failed("master's pipeline made no preview", free)
      picture == null -> ExperimentOutcome.Failed("master's pipeline made no picture", free)
      else -> ExperimentOutcome.Sent(picture, preview, free)
    }
  }

  private fun getBitmapFromUri(uri: Uri): ImageBitmap? =
    try {
      ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)).also { sendBitmapConfigs += "${it.config}" }.asImageBitmap()
    } catch (e: Exception) {
      null
    }

  private fun loadedImage(source: ExperimentSource): ExperimentOutcome {
    val data = source.readFile()
    if (!isImageFile(data)) return ExperimentOutcome.Failed("isImageFile refused the file")
    return shown(decodeSampledBitmapFromByteArray(data, 1000, 1000).asImageBitmap())
  }

  private fun fullScreenImage(source: ExperimentSource): ExperimentOutcome {
    val data = source.readFile()
    val (width, height) = boundedImageSize(data)
    return shown(bitmapFactoryDecode(data, width, height).asImageBitmap())
  }

  private fun playedAnimation(source: ExperimentSource): ExperimentOutcome {
    val drawable = animatedDrawable(source.readFile()) ?: return ExperimentOutcome.Failed("ImageDecoder made no animated drawable")
    val width = drawable.intrinsicWidth
    val height = drawable.intrinsicHeight
    val frame = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(frame)
    val schedule = FrameSchedule()
    drawable.setBounds(0, 0, width, height)
    drawable.callback = schedule
    drawable.repeatCount = 0
    drawable.start()
    val deadline = SystemClock.uptimeMillis() + ANIMATION_DEADLINE_MILLIS
    try {
      while (drawable.isRunning) {
        if (SystemClock.uptimeMillis() > deadline) {
          drawable.stop()
          return ExperimentOutcome.Failed("the animation did not end within $ANIMATION_DEADLINE_MILLIS ms", frame::recycle)
        }
        schedule.next = 0L
        drawable.draw(canvas)
        if (drawable.isRunning) Thread.sleep((schedule.next - SystemClock.uptimeMillis()).coerceAtLeast(1))
      }
    } finally {
      drawable.callback = null
    }
    return ExperimentOutcome.Shown(width, height, width * height * 4L * source.frames, frame::recycle)
  }

  private fun animatedDrawable(data: ByteArray): AnimatedImageDrawable? {
    val bytes = data.copyOf()
    val imageSource = if (Build.VERSION.SDK_INT >= 31) ImageDecoder.createSource(bytes) else ImageDecoder.createSource(ByteBuffer.wrap(bytes))
    return ImageDecoder.decodeDrawable(imageSource) { decoder, _, _ ->
      decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
      decoder.memorySizePolicy = ImageDecoder.MEMORY_POLICY_DEFAULT
      decoder.isUnpremultipliedRequired = false
    } as? AnimatedImageDrawable
  }
}

private class FrameSchedule : Drawable.Callback {
  var next = 0L

  override fun invalidateDrawable(who: Drawable) {}

  override fun scheduleDrawable(who: Drawable, what: Runnable, `when`: Long) {
    next = `when`
  }

  override fun unscheduleDrawable(who: Drawable, what: Runnable) {}
}

private fun shown(image: ImageBitmap): ExperimentOutcome = ExperimentOutcome.Shown(image.width, image.height, image.asAndroidBitmap().byteCount.toLong(), image.asAndroidBitmap()::recycle)

private fun sampled(side: Int, sampleSize: Int, format: String): Int = when (format) {
  StillFormat.Jpeg.id -> (side + sampleSize - 1) / sampleSize
  StillFormat.Png.id -> side / sampleSize
  else -> (side.toDouble() / sampleSize).roundToInt()
}

private fun compressFormat(format: StillFormat): Bitmap.CompressFormat = when (format) {
  StillFormat.Jpeg -> Bitmap.CompressFormat.JPEG
  StillFormat.Png -> Bitmap.CompressFormat.PNG
  StillFormat.Webp -> webpFormat
}

@Suppress("DEPRECATION")
private val webpFormat = if (Build.VERSION.SDK_INT >= 30) Bitmap.CompressFormat.WEBP_LOSSY else Bitmap.CompressFormat.WEBP

private fun procText(path: String): String =
  try {
    File(path).readText().trim()
  } catch (e: Exception) {
    "unreadable: $e"
  }

private fun resizeImageToStrSize(image: ImageBitmap, maxDataSize: Long): String? =
  chatBenchMasterResizeImageUri(compressImageData(image, image.hasAlpha).toByteArray().toDirectBuffer(), maxDataSize.toInt()).ifEmpty { null }

private fun resizeImageToDataSize(image: ImageBitmap, usePng: Boolean, maxDataSize: Long): ByteArray? =
  chatBenchMasterResizeImage(compressImageData(image, usePng).toByteArray().toDirectBuffer(), maxDataSize.toInt(), if (usePng) 1 else 0)
    .ifEmpty { null }
    ?.let { java.util.Base64.getDecoder().decode(it) }

private fun compressImageData(bitmap: ImageBitmap, usePng: Boolean): ByteArrayOutputStream {
  val stream = ByteArrayOutputStream()
  bitmap.asAndroidBitmap().compress(if (!usePng) Bitmap.CompressFormat.JPEG else Bitmap.CompressFormat.PNG, 85, stream)
  return stream
}

private fun base64ToBitmap(base64ImageString: String): ImageBitmap? {
  val imageString = base64ImageString
    .removePrefix("data:image/png;base64,")
    .removePrefix("data:image/jpg;base64,")
  val imageBytes = Base64.decode(imageString, Base64.NO_WRAP)
  val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
  BitmapFactory.decodeByteArray(imageBytes, 0, imageBytes.size, options)
  if (options.outWidth <= 0 || options.outHeight <= 0 || options.outWidth > MAX_IMAGE_DIMENSION || options.outHeight > MAX_IMAGE_DIMENSION || options.outHeight > options.outWidth * 256) {
    return null
  }
  return BitmapFactory.decodeByteArray(imageBytes, 0, imageBytes.size).asImageBitmap()
}

private fun decodeSampledBitmapFromByteArray(data: ByteArray, reqWidth: Int, reqHeight: Int, maxDimension: Int = MAX_SOURCE_IMAGE_DIMENSION): Bitmap {
  return BitmapFactory.Options().run {
    inJustDecodeBounds = true
    BitmapFactory.decodeByteArray(data, 0, data.size, this)
    if (outWidth !in 1..maxDimension || outHeight !in 1..maxDimension) throw IOException("Image dimensions exceed limit")
    inSampleSize = calculateInSampleSize(this, reqWidth, reqHeight)
    inJustDecodeBounds = false

    BitmapFactory.decodeByteArray(data, 0, data.size, this)
      ?: throw IOException("Unable to decode image")
  }
}

private fun boundedImageSize(data: ByteArray): Pair<Int, Int> =
  BitmapFactory.Options().run {
    inJustDecodeBounds = true
    BitmapFactory.decodeByteArray(data, 0, data.size, this)
    val sampleSize = calculateInSampleSize(this, MAX_IMAGE_DIMENSION, MAX_IMAGE_DIMENSION)
    outWidth / sampleSize to outHeight / sampleSize
  }

private fun calculateInSampleSize(options: BitmapFactory.Options, reqWidth: Int, reqHeight: Int): Int {
  val (height: Int, width: Int) = options.run { outHeight to outWidth }
  var inSampleSize = 1

  if (height > reqHeight || width > reqWidth) {
    val halfHeight: Int = height / 2
    val halfWidth: Int = width / 2
    while (halfHeight / inSampleSize >= reqHeight && halfWidth / inSampleSize >= reqWidth) {
      inSampleSize *= 2
    }
  }
  while ((width / inSampleSize).toLong() * (height / inSampleSize) > MAX_DECODED_PIXELS) {
    inSampleSize *= 2
  }

  return inSampleSize
}

private fun bitmapFactoryDecode(data: ByteArray, dstWidth: Int, dstHeight: Int): Bitmap {
  val buffered = data.copyOf()
  val options = BitmapFactory.Options()
  options.inJustDecodeBounds = true
  BitmapFactory.decodeStream(ByteArrayInputStream(buffered), null, options)
  options.inJustDecodeBounds = false
  val orientation = if (options.outMimeType in EXIF_MIME_TYPES) {
    ExifInterface(ByteArrayInputStream(buffered)).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
  } else ExifInterface.ORIENTATION_NORMAL
  check(orientation == ExifInterface.ORIENTATION_NORMAL || orientation == ExifInterface.ORIENTATION_UNDEFINED) { "EXIF orientation $orientation, which the sources do not have" }
  options.inMutable = false
  options.inPremultiplied = true
  options.inPreferredConfig = Bitmap.Config.ARGB_8888
  options.inSampleSize = maxOf((options.outWidth / dstWidth).takeHighestOneBit(), (options.outHeight / dstHeight).takeHighestOneBit()).coerceAtLeast(1)
  val scale = minOf(dstWidth / (options.outWidth / options.inSampleSize.toDouble()), dstHeight / (options.outHeight / options.inSampleSize.toDouble())).coerceAtMost(1.0)
  options.inScaled = scale != 1.0
  if (options.inScaled) {
    options.inDensity = Int.MAX_VALUE
    options.inTargetDensity = (Int.MAX_VALUE * scale).roundToInt()
  }
  return BitmapFactory.decodeStream(ByteArrayInputStream(buffered), null, options) ?: throw IOException("BitmapFactory returned a null bitmap")
}
