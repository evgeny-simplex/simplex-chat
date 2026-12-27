package chat.simplex.app

import android.app.Instrumentation
import android.graphics.*
import android.graphics.drawable.AnimatedImageDrawable
import android.os.Bundle
import android.util.Base64
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.unit.IntSize
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import chat.simplex.common.model.ChatController
import chat.simplex.common.model.CryptoFile
import chat.simplex.common.model.encryptCryptoFile
import chat.simplex.common.platform.*
import chat.simplex.testjni.Allocator
import org.json.JSONObject
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import kotlin.random.Random

private const val CONTROLLER_WAIT_NANOS = 60_000_000_000L

private const val MASTER_ROW_SIDE = 1000

@RunWith(AndroidJUnit4::class)
class PictureBenchTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val dir = File(instrumentation.targetContext.cacheDir, "picture-bench").apply { mkdirs() }

  @Test
  fun bench() {
    val case = InstrumentationRegistry.getArguments().getString("case") ?: ""
    assumeTrue("the case argument is not set", case.isNotEmpty())
    val variant = InstrumentationRegistry.getArguments().getString("variant") ?: ""
    val scenario = InstrumentationRegistry.getArguments().getString("scenario") ?: ""
    val round = InstrumentationRegistry.getArguments().getString("round") ?: ""
    val animations = case.removePrefix("animations-").toIntOrNull()
    val lines = when {
      case == "send" -> sendRows()
      case == "display" -> displayRows()
      case == "header" -> headerRows()
      case == "wait" -> waitRows()
      case == "memory" -> listOf("| shown pictures | $variant | ${displayMemory(variant)} |")
      case == "memory-steps" -> displayMemorySteps(variant)
      case == "memory-files" -> memoryFiles()
      case == "memory-release" -> memoryRelease(variant, scenario, round)
      animations != null -> listOf("| $animations animations | $variant | ${animationsMemory(animations, variant)} |")
      else -> error("unknown case $case")
    }
    instrumentation.sendStatus(0, Bundle().apply { putString(Instrumentation.REPORT_KEY_STREAMRESULT, lines.joinToString("") { "BENCH $it\n" }) })
  }

  private class Picture(val name: String, val file: File)

  private fun pictures(): List<Picture> {
    fun written(name: String, format: Bitmap.CompressFormat, bitmap: () -> Bitmap) =
      File(dir, name).also { file -> if (!file.exists()) file.outputStream().use { bitmap().compress(format, 90, it) } }
    fun photo(width: Int, height: Int) = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { bitmap ->
      val random = Random(1)
      Canvas(bitmap).apply {
        drawPaint(Paint().apply { shader = LinearGradient(0f, 0f, width.toFloat(), height.toFloat(), Color.rgb(40, 90, 160), Color.rgb(230, 180, 90), Shader.TileMode.CLAMP) })
        val paint = Paint()
        repeat(400) {
          paint.color = Color.rgb(random.nextInt(256), random.nextInt(256), random.nextInt(256))
          val x = random.nextInt(width).toFloat()
          val y = random.nextInt(height).toFloat()
          drawOval(x, y, x + random.nextInt(40, 400), y + random.nextInt(40, 400), paint)
        }
      }
    }
    fun screenshot(width: Int, height: Int) = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { bitmap ->
      Canvas(bitmap).apply {
        drawColor(Color.WHITE)
        val paint = Paint().apply { color = Color.DKGRAY }
        for (y in 40 until height step 48) for (x in 30 until width - 200 step 37) drawRect(x.toFloat(), y.toFloat(), x + 24f, y + 18f, paint)
      }
    }
    return listOf(
      Picture("photo 4032 x 3024 JPEG", written("photo.jpg", Bitmap.CompressFormat.JPEG) { photo(4032, 3024) }),
      Picture("photo 1600 x 1200 JPEG", written("chat-photo.jpg", Bitmap.CompressFormat.JPEG) { photo(1600, 1200) }),
      Picture("screenshot 1179 x 2556 PNG", written("screenshot.png", Bitmap.CompressFormat.PNG) { screenshot(1179, 2556) }),
    )
  }

  private fun previewUri(picture: Picture): String =
    JSONObject(chatPrepareImage(picture.file.path, -1, """{"picked":true,"square":false,"previewMaxSize":14000}""")).getString("preview")

  private fun masterDecode(data: ByteArray, required: Int): Bitmap = BitmapFactory.Options().run {
    inJustDecodeBounds = true
    BitmapFactory.decodeByteArray(data, 0, data.size, this)
    var sampleSize = 1
    if (outHeight > required || outWidth > required) {
      while (outHeight / 2 / sampleSize >= required && outWidth / 2 / sampleSize >= required) sampleSize *= 2
    }
    while ((outWidth / sampleSize).toLong() * (outHeight / sampleSize) > MAX_PICTURE_SIDE.toLong() * MAX_PICTURE_SIDE) sampleSize *= 2
    inSampleSize = sampleSize
    inJustDecodeBounds = false
    BitmapFactory.decodeByteArray(data, 0, data.size, this)
  }

  private fun masterPreview(preview: String): Bitmap {
    val bytes = Base64.decode(preview.substringAfter(";base64,"), Base64.NO_WRAP)
    return BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
  }

  private fun timed(action: () -> Pair<Int, Int>): Pair<Double, Pair<Int, Int>> {
    repeat(2) { action() }
    var size = action()
    val times = List(7) {
      val start = System.nanoTime()
      size = action()
      (System.nanoTime() - start) / 1e6
    }
    return times.sorted()[times.size / 2] to size
  }

  private fun sendRows(): List<String> = pictures().map { picture ->
    val (ms, sizes) = timed {
      val prepared = JSONObject(chatPrepareImage(picture.file.path, -1, """{"picked":true,"square":false,"picture":{"maxSize":261120,"format":"auto"},"previewMaxSize":14000}"""))
      check(prepared.getString("type") == "prepared") { "${picture.name}: $prepared" }
      Base64.decode(prepared.getString("picture"), Base64.DEFAULT).size to prepared.getString("preview").length
    }
    "| ${picture.name} | ${"%.1f".format(ms)} | ${sizes.first} | ${sizes.second} |"
  }

  private fun displayRows(): List<String> = pictures().flatMap { picture ->
    val bytes = picture.file.readBytes()
    val preview = previewUri(picture)
    val metrics = instrumentation.targetContext.resources.displayMetrics
    val box = chatPictureBox((minOf(500f, metrics.widthPixels / metrics.density - 100f) * metrics.density).toInt())
    listOf(
      Triple("chat, box of the row's width", { masterDecode(bytes, MAX_PICTURE_SIDE).let { it.width to it.height } }, { coreDecode(picture.file.path, box).let { it.width to it.height } }),
      Triple("full screen", { masterDecode(bytes, MAX_PICTURE_SIDE).let { it.width to it.height } }, { coreDecode(picture.file.path, sourceBox).let { it.width to it.height } }),
      Triple("its preview, ${preview.length} characters", { masterPreview(preview).let { it.width to it.height } }, { coreDecode(preview, pictureBox).let { it.width to it.height } }),
    ).map { (shownAs, master, core) ->
      val (masterMs, masterSize) = timed(master)
      val (coreMs, coreSize) = timed(core)
      "| ${picture.name} | $shownAs | ${"%.1f".format(masterMs)} | ${"%.1f".format(coreMs)} | ${masterSize.first} x ${masterSize.second} | ${coreSize.first} x ${coreSize.second} |"
    }
  }

  private fun headerRows(): List<String> {
    val deadline = System.nanoTime() + CONTROLLER_WAIT_NANOS
    while (!ChatController.hasChatCtrl()) {
      check(System.nanoTime() < deadline) { "the chat controller starts within ${CONTROLLER_WAIT_NANOS / 1_000_000_000L} s" }
      Thread.sleep(100)
    }
    return pictures().map { picture ->
      val encrypted = File(dir, "encrypted-${picture.file.name}")
      val cryptoArgs = encryptCryptoFile(picture.file.path, encrypted.path)
      val (plainMs, size) = timed { pictureSize(picture.file.path, null)!!.let { it.width to it.height } }
      val (encryptedMs, _) = timed { pictureSize(encrypted.path, cryptoArgs)!!.let { it.width to it.height } }
      "| ${picture.name} | ${"%.1f".format(plainMs)} | ${"%.1f".format(encryptedMs)} | ${size.first} x ${size.second} |"
    }
  }

  private fun waitRows(): List<String> {
    val pictures = pictures()
    val preview = previewUri(pictures[1])
    val gif = File(dir, "animation.gif").apply { writeBytes(benchGif()) }.path
    return listOf(
      "| none | ${previewWaits(preview, 0, null)} |",
      "| 4 threads opening the 4032 x 3024 photo at full size | ${previewWaits(preview, 4) { coreDecode(pictures[0].file.path, sourceBox) }} |",
      "| 4 threads opening the 1600 x 1200 photo at full size | ${previewWaits(preview, 4) { coreDecode(pictures[1].file.path, sourceBox) }} |",
      "| 5 threads playing animations without delay | ${previewWaits(preview, 5) { playedFrames(gif) }} |",
    )
  }

  private fun displayMemory(variant: String): Long {
    val kept = mutableListOf<Any>()
    for (picture in pictures()) {
      val preview = previewUri(picture)
      if (variant == "master") {
        kept += masterDecode(picture.file.readBytes(), MAX_PICTURE_SIDE)
        kept += masterPreview(preview)
      } else {
        kept += coreDecode(picture.file.path, sourceBox)
        kept += coreDecode(preview, pictureBox)
      }
    }
    return residentMB("VmHWM")
  }

  private fun displayMemorySteps(variant: String): List<String> {
    fun step(name: String) = "| $name | $variant | ${residentMB("VmRSS")} | ${residentMB("VmHWM")} |"
    val kept = mutableListOf<Any>()
    val lines = mutableListOf(step("start"))
    for (picture in pictures()) {
      val preview = previewUri(picture)
      lines += step("${picture.name}: its preview prepared")
      kept += if (variant == "master") masterDecode(picture.file.readBytes(), MAX_PICTURE_SIDE) else coreDecode(picture.file.path, sourceBox)
      lines += step("${picture.name}: shown")
      kept += if (variant == "master") masterPreview(preview) else coreDecode(preview, pictureBox)
      lines += step("${picture.name}: its preview shown")
    }
    return lines
  }

  private fun previewFile(picture: Picture) = File(dir, "${picture.file.name}.preview")

  private fun memoryFiles(): List<String> {
    pictures().forEach { previewFile(it).writeText(previewUri(it)) }
    return emptyList()
  }

  private class Shown(val name: String, val master: () -> Any, val core: () -> Any)

  private fun shownSteps(scenario: String): List<Shown> {
    val metrics = instrumentation.targetContext.resources.displayMetrics
    val row = chatPictureBox((minOf(500f, metrics.widthPixels / metrics.density - 100f) * metrics.density).toInt())
    val screen = IntSize(metrics.widthPixels, metrics.heightPixels)
    return pictures().flatMap { picture ->
      val preview = previewFile(picture).readText()
      val bytes by lazy { picture.file.readBytes() }
      val previewShown = Shown("${picture.name}: its preview", { masterPreview(preview) }, { coreDecode(preview, pictureBox) })
      when (scenario) {
        "whole" -> listOf(previewShown, Shown("${picture.name}: whole", { masterDecode(picture.file.readBytes(), MAX_PICTURE_SIDE) }, { coreDecode(picture.file.path, sourceBox) }))
        "shown" -> listOf(
          previewShown,
          Shown("${picture.name}: in its row", { masterDecode(bytes, MASTER_ROW_SIDE) to bytes }, { coreDecode(picture.file.path, row) }),
          Shown("${picture.name}: full screen", { masterDecode(bytes, MAX_PICTURE_SIDE) }, { coreDecode(picture.file.path, screen) }),
        )
        else -> error("unknown scenario $scenario")
      }
    }
  }

  private fun memoryRelease(variant: String, scenario: String, round: String): List<String> {
    val release: (() -> Int)? = when (variant) {
      "master", "core" -> null
      "core-purge" -> Allocator::purge
      "core-purge-all" -> Allocator::purgeAll
      else -> error("unknown variant $variant")
    }
    val steps = shownSteps(scenario)
    val lines = mutableListOf<String>()
    val releaseMs = mutableListOf<Double>()
    val released = sortedSetOf<Int>()
    fun shown(pass: Int, step: Shown): Any {
      val start = System.nanoTime()
      val picture = if (variant == "master") step.master() else step.core()
      lines += "| step | $scenario | $variant | $round | $pass | ${step.name} | ${"%.1f".format((System.nanoTime() - start) / 1e6)} |"
      return picture
    }
    fun queueEmptied() {
      if (release != null) {
        val start = System.nanoTime()
        released += release()
        releaseMs += (System.nanoTime() - start) / 1e6
      }
    }
    fun mappings(phase: String) = residentKBByGroup().map { (group, kb) -> "| mapping | $scenario | $variant | $round | $phase | $group | $kb |" }
    val start = residentKB("VmRSS")
    lines += mappings("start")
    val kept = steps.map { step -> shown(1, step).also { queueEmptied() } }
    lines += "| rss | $scenario | $variant | $round | $start | ${residentKB("VmRSS")} | ${residentKB("VmHWM")} |"
    lines += mappings("after")
    steps.forEach { step ->
      recycled(shown(2, step))
      queueEmptied()
    }
    check(kept.size == steps.size)
    lines += "| release | $scenario | $variant | $round | ${releaseMs.size} | ${"%.2f".format(releaseMs.sum())} | ${"%.2f".format(releaseMs.maxOrNull() ?: 0.0)} | ${released.joinToString(" ")} |"
    return lines
  }

  private fun recycled(picture: Any) {
    when (picture) {
      is Bitmap -> picture.recycle()
      is ImageBitmap -> picture.asAndroidBitmap().recycle()
      is Pair<*, *> -> recycled(picture.first!!)
      else -> error("not a picture: $picture")
    }
  }

  private fun residentKB(field: String): Long =
    File("/proc/self/status").readLines().first { it.startsWith("$field:") }.split(Regex("\\s+"))[1].toLong()

  private fun residentKBByGroup(): Map<String, Long> {
    val address = Regex("[0-9a-f]+-[0-9a-f]+")
    val groups = listOf("scudo:secondary", "scudo:primary", "dalvik")
    val resident = sortedMapOf<String, Long>()
    var group = ""
    File("/proc/self/smaps").forEachLine { line ->
      val fields = line.split(Regex("\\s+"), limit = 6)
      when {
        address.matches(fields[0]) -> group = groups.firstOrNull { fields.getOrNull(5)?.contains(it) == true } ?: "other"
        fields[0] == "Rss:" -> resident.merge(group, fields[1].toLong(), Long::plus)
      }
    }
    return resident
  }

  private fun animationsMemory(count: Int, variant: String): Long {
    val gif = benchGif()
    val files = List(count) { CryptoFile(File(dir, "animation-$it.gif").apply { writeBytes(gif) }.path, null) }
    val before = residentMB("VmRSS")
    if (variant == "master") {
      val stills = files.map { masterDecode(File(it.filePath).readBytes(), 1000).asImageBitmap() }
      val drawables = files.map { file ->
        (ImageDecoder.decodeDrawable(ImageDecoder.createSource(ByteBuffer.wrap(File(file.filePath).readBytes()))) as AnimatedImageDrawable).apply {
          setBounds(0, 0, BENCH_ANIMATION_WIDTH, BENCH_ANIMATION_HEIGHT)
        }
      }
      instrumentation.runOnMainSync { drawables.forEach { it.start() } }
      val canvas = Canvas(Bitmap.createBitmap(BENCH_ANIMATION_WIDTH, BENCH_ANIMATION_HEIGHT, Bitmap.Config.ARGB_8888))
      val end = System.nanoTime() + BENCH_SECONDS * 1_000_000_000L
      while (System.nanoTime() < end) {
        instrumentation.runOnMainSync { drawables.forEach { it.draw(canvas) } }
        Thread.sleep(16)
      }
      check(stills.size == drawables.size)
      instrumentation.runOnMainSync { drawables.forEach { it.stop() } }
    } else {
      isAppOnForeground = true
      playAnimations(files, sourceBox)
    }
    return residentMB("VmRSS") - before
  }
}
