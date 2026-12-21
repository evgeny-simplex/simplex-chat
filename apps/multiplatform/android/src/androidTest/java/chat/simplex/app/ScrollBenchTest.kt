package chat.simplex.app

import android.app.ActivityManager
import android.app.Instrumentation
import android.content.Context
import android.graphics.*
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Base64
import android.view.FrameMetrics
import android.view.Window
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import chat.simplex.common.model.CIFile
import chat.simplex.common.model.CIFileStatus
import chat.simplex.common.model.CIMedia
import chat.simplex.common.model.CIMediaSize
import chat.simplex.common.model.ChatController.appPrefs
import chat.simplex.common.model.CryptoFile
import chat.simplex.common.model.FileProtocol
import chat.simplex.common.model.LinkPreview
import chat.simplex.common.platform.LocalPictureProbe
import chat.simplex.common.platform.chatImageOpen
import chat.simplex.common.platform.getAppFilePath
import chat.simplex.common.platform.pictureDecodeProbe
import chat.simplex.common.views.chat.item.CIImageView
import chat.simplex.common.views.helpers.ChatItemLinkView
import chat.simplex.common.views.helpers.ProfileImage
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.random.Random

private const val ROWS = 200
private const val ROUNDS = 3
private const val SPEED_DP_PER_SECOND = 1500f
private const val SETTLE_MILLIS = 10_000L
private const val SCROLL_WAIT_MINUTES = 20L
private const val AVATARS = 8
private const val MAX_PREVIEW_CHARACTERS = 14000

@RunWith(AndroidJUnit4::class)
class ScrollBenchTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val rowsFile = File(instrumentation.targetContext.filesDir, "scroll-bench-rows.tsv")

  @Test
  fun bench() {
    val case = InstrumentationRegistry.getArguments().getString("case") ?: ""
    assumeTrue("the case argument is not set", case.isNotEmpty())
    val variant = InstrumentationRegistry.getArguments().getString("variant") ?: ""
    val lines = when (case) {
      "prepare" -> prepare()
      "scroll" -> scroll(variant)
      else -> error("unknown case $case")
    }
    lines.chunked(200).forEach { chunk ->
      instrumentation.sendStatus(0, Bundle().apply { putString(Instrumentation.REPORT_KEY_STREAMRESULT, chunk.joinToString("") { "SCROLL $it\n" }) })
    }
  }

  private class ChatRow(val kind: String, val avatar: String, val preview: String, val fileName: String)

  private fun kindOf(index: Int): String = when (index % 10) {
    4, 5 -> "screenshot 1179 x 2556 PNG"
    6 -> "photo 4032 x 3024 JPEG"
    7, 8 -> "link preview"
    else -> "photo 1600 x 1200 JPEG"
  }

  private fun prepare(): List<String> {
    val avatars = List(AVATARS) { dataUri(avatar(it), 90) }
    val rows = List(ROWS) { index ->
      val kind = kindOf(index)
      val picture = when (kind) {
        "screenshot 1179 x 2556 PNG" -> screenshot(1179, 2556, index)
        "photo 4032 x 3024 JPEG" -> photo(4032, 3024, index)
        "link preview" -> photo(1200, 630, index)
        else -> photo(1600, 1200, index)
      }
      val fileName = if (kind == "link preview") "" else "scroll-$index.${if (kind.endsWith("PNG")) "png" else "jpg"}"
      if (fileName.isNotEmpty()) {
        File(getAppFilePath(fileName)).apply { parentFile?.mkdirs() }.outputStream().use {
          picture.compress(if (fileName.endsWith("png")) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG, 90, it)
        }
      }
      val preview = preview(picture)
      picture.recycle()
      ChatRow(kind, avatars[index % AVATARS], preview, fileName)
    }
    rowsFile.writeText(rows.joinToString("") { "${it.kind}\t${it.avatar}\t${it.preview}\t${it.fileName}\n" })
    return listOf()
  }

  private fun scroll(variant: String): List<String> {
    Thread.sleep(SETTLE_MILLIS)
    val rows = rowsFile.readLines().filter { it.isNotEmpty() }.map { line -> line.split("\t").let { ChatRow(it[0], it[1], it[2], it[3]) } }
    val appearances = mutableListOf<Appearance>()
    val frames = FrameLog()
    val scrolled = CountDownLatch(1)
    var window = 0L to 0L
    val blurRadius = appPrefs.privacyMediaBlurRadius.get()
    appPrefs.privacyMediaBlurRadius.set(0)
    val reads = Collections.synchronizedList(mutableListOf<Read>())
    val open = chatImageOpen
    chatImageOpen = { source, key, nonce, picked, maxWidth, maxHeight, info ->
      if (maxWidth == 0 && maxHeight == 0) {
        val readStart = System.nanoTime()
        open(source, key, nonce, picked, maxWidth, maxHeight, info).also {
          reads += Read(if (source.startsWith("data:")) "previews" else "files", System.nanoTime() - readStart, Looper.myLooper() == Looper.getMainLooper())
        }
      } else {
        open(source, key, nonce, picked, maxWidth, maxHeight, info)
      }
    }
    val decodes = Collections.synchronizedList(mutableListOf<Decode>())
    val decodeProbe = pictureDecodeProbe
    pictureDecodeProbe = { lane, picture, requested, started, ended -> decodes += Decode(lane, picture, requested, started, ended) }
    try {
      ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
        scenario.onActivity { activity ->
          frames.listen(activity.window)
          activity.setContent {
            val state = rememberLazyListState()
            val speed = with(LocalDensity.current) { SPEED_DP_PER_SECOND.dp.toPx() }
            LazyColumn(Modifier.fillMaxSize(), state) {
              items(rows.size, key = { it }, contentType = { rows[it].kind }) { index ->
                val row = rows[index]
                val appearance = remember { Appearance(index, row.kind).also { appearances += it } }
                DisposableEffect(appearance) { onDispose { appearance.left = System.nanoTime() } }
                val probe = remember { { shown: String -> appearance.draw(shown) } }
                CompositionLocalProvider(LocalPictureProbe provides probe) {
                  Box(Modifier.drawBehind { appearance.draw("row") }) { RowView(row) }
                }
              }
            }
            LaunchedEffect(Unit) {
              withFrameNanos {}
              kotlinx.coroutines.delay(1000)
              val start = System.nanoTime()
              repeat(ROUNDS) {
                for (direction in listOf(1f, -1f)) {
                  state.scroll {
                    var last = withFrameNanos { it }
                    while (true) {
                      val now = withFrameNanos { it }
                      val delta = speed * (now - last) / 1e9f * direction
                      last = now
                      if (delta != 0f && abs(scrollBy(delta)) < abs(delta) / 2) break
                    }
                  }
                }
              }
              window = start to System.nanoTime()
              scrolled.countDown()
            }
          }
        }
        check(scrolled.await(SCROLL_WAIT_MINUTES, TimeUnit.MINUTES)) { "the scroll ends within $SCROLL_WAIT_MINUTES min" }
        Thread.sleep(500)
        scenario.onActivity { frames.stop() }
      }
    } finally {
      chatImageOpen = open
      pictureDecodeProbe = decodeProbe
      appPrefs.privacyMediaBlurRadius.set(blurRadius)
    }
    fun ms(value: Double?): String = value?.let { "%.2f".format(it) } ?: "-"
    fun readLine(source: String): String {
      val chosen = synchronized(reads) { reads.filter { it.source == source } }
      val times = chosen.map { it.nanos / 1e6 }
      val sorted = times.sorted()
      return "READS | $variant | $source | ${times.size} | ${chosen.count { it.main }} | ${ms(times.firstOrNull())} | ${ms(sorted.getOrNull((sorted.size - 1) / 2))} | " +
        "${ms(sorted.getOrNull(((sorted.size - 1) * 95 + 50) / 100))} | ${ms(sorted.lastOrNull())} | - |"
    }
    val shownAt = { time: Long -> frames.endOfFrameAt(time) ?: time }
    val firsts = appearances.groupBy { it.row }.mapValues { (_, list) -> list.minBy { it.composed } }.values.toSet()
    fun rowLine(shown: String, select: (Appearance) -> Boolean, time: (Appearance) -> Long?): String {
      val chosen = appearances.filter(select)
      val fromComposition = chosen.mapNotNull { a -> time(a)?.let { (shownAt(it) - a.composed) / 1e6 } }.sorted()
      val fromScreen = chosen.mapNotNull { a -> a.drawn["row"]?.let { row -> time(a)?.let { (shownAt(it) - shownAt(row)) / 1e6 } } }.sorted()
      val onScreen = chosen.count { it.drawn["row"] != null }
      return "ROWS | $shown | $variant | ${chosen.size} | ${percentile(fromComposition, 50)} | ${percentile(fromComposition, 95)} | ${maximum(fromComposition)} | " +
        "$onScreen | ${percentile(fromScreen, 50)} | ${percentile(fromScreen, 95)} | ${maximum(fromScreen)} | ${onScreen - fromScreen.size} |"
    }
    val pictureRow = { a: Appearance -> a.kind != "link preview" }
    val anyImage = { a: Appearance -> listOfNotNull(a.drawn["preview"], a.drawn["picture"]).minOrNull() }
    val (start, end) = window
    val inWindow = frames.frames.filter { it.vsync in start..end }
    val durations = inWindow.map { it.total / 1e6 }.sorted()
    val steps = inWindow.zipWithNext { a, b -> (b.end - a.end) / 1e6 }.sorted()
    val janky = inWindow.count { it.total > it.deadline }
    val rowOfFile = rows.indices.associateBy { rows[it].fileName.hashCode().toLong() }
    val rowOfPreview = rows.indices.associateBy { rows[it].preview }
    fun at(time: Long?): String = time?.let { "%.1f".format((it - start) / 1e6) } ?: "-"
    val memoryClass = (instrumentation.targetContext.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).memoryClass
    val details = listOf("WINDOW | $variant | ${at(end)} | $memoryClass | ${Runtime.getRuntime().availableProcessors()} |") +
      appearances.map { a ->
        "APPEAR | $variant | ${a.row} | ${a.kind} | ${at(a.composed)} | ${at(a.drawn["row"]?.let(shownAt))} | ${at(a.drawn["preview"]?.let(shownAt))} | " +
          "${at(a.drawn["picture"]?.let(shownAt))} | ${at(a.drawn["link"]?.let(shownAt))} | ${at(a.left.takeIf { it != 0L })} |"
      } +
      synchronized(decodes) { decodes.toList() }.map { d ->
        val row = if (d.lane == "pictures") d.picture.substringBefore(' ').toLongOrNull()?.let { rowOfFile[it] } else rowOfPreview[d.picture]
        "DECODE | $variant | ${d.lane} | ${row ?: -1} | ${at(d.requested)} | ${at(d.started.takeIf { it != 0L })} | ${at(d.ended)} |"
      }
    return listOf(
      rowLine("avatar", { true }) { it.drawn["avatar"] },
      rowLine("link preview", { !pictureRow(it) }) { it.drawn["link"] },
      rowLine("picture row: its preview or picture", pictureRow, anyImage),
      rowLine("picture row: its picture", pictureRow) { it.drawn["picture"] },
      rowLine("picture row, first appearance: its preview or picture", { pictureRow(it) && it in firsts }, anyImage),
      rowLine("picture row, first appearance: its picture", { pictureRow(it) && it in firsts }) { it.drawn["picture"] },
      "FRAMES | $variant | ${inWindow.size} | ${"%.1f".format((end - start) / 1e9)} | ${percentile(durations, 50)} | ${percentile(durations, 95)} | ${maximum(durations)} | " +
        "${percentile(steps, 50)} | ${percentile(steps, 95)} | ${maximum(steps)} | $janky | ${frames.dropped} | ${statusMB("VmHWM")} | ${statusMB("VmRSS")} |",
      readLine("files"),
      readLine("previews"),
    ) + details
  }

  private class Read(val source: String, val nanos: Long, val main: Boolean)

  private class Decode(val lane: String, val picture: String, val requested: Long, val started: Long, val ended: Long)

  private fun maximum(sorted: List<Double>): String = sorted.lastOrNull()?.let { "%.1f".format(it) } ?: "-"

  private class Appearance(val row: Int, val kind: String) {
    val composed = System.nanoTime()
    val drawn = HashMap<String, Long>()
    var left = 0L

    fun draw(shown: String) {
      if (shown !in drawn) drawn[shown] = System.nanoTime()
    }
  }

  private class Frame(val vsync: Long, val total: Long, val deadline: Long) {
    val end = vsync + total
  }

  private class FrameLog {
    val frames = mutableListOf<Frame>()
    var dropped = 0
    private val thread = HandlerThread("frame-metrics").apply { start() }
    private var window: Window? = null
    private val listener = Window.OnFrameMetricsAvailableListener { _, metrics, dropCount ->
      synchronized(this) {
        dropped += dropCount
        if (metrics.getMetric(FrameMetrics.FIRST_DRAW_FRAME) == 0L) {
          val deadline = if (Build.VERSION.SDK_INT >= 31) metrics.getMetric(FrameMetrics.DEADLINE) else 16_666_667L
          frames += Frame(metrics.getMetric(FrameMetrics.INTENDED_VSYNC_TIMESTAMP), metrics.getMetric(FrameMetrics.TOTAL_DURATION), deadline)
        }
      }
    }

    fun listen(window: Window) {
      this.window = window
      window.addOnFrameMetricsAvailableListener(listener, Handler(thread.looper))
    }

    fun stop() {
      window?.removeOnFrameMetricsAvailableListener(listener)
      thread.quitSafely()
    }

    fun endOfFrameAt(time: Long): Long? = synchronized(this) { frames.lastOrNull { it.vsync <= time }?.end }
  }

  private fun percentile(sorted: List<Double>, p: Int): String =
    if (sorted.isEmpty()) "-" else "%.1f".format(sorted[((sorted.size - 1) * p + 50) / 100])

  private fun statusMB(field: String): Long =
    File("/proc/self/status").readLines().first { it.startsWith("$field:") }.split(Regex("\\s+"))[1].toLong() / 1024

  @Composable
  private fun RowView(row: ChatRow) {
    val showMenu = remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp)) {
      ProfileImage(31.dp, row.avatar)
      Spacer(Modifier.width(8.dp))
      if (row.fileName.isEmpty()) {
        ChatItemLinkView(LinkPreview("https://simplex.chat/blog/${row.preview.length}", "SimpleX Chat: private and secure messenger without any user IDs", "", row.preview), mediaOf(row.kind), showMenu) {}
      } else {
        val file = remember { CIFile(fileId = row.fileName.hashCode().toLong(), fileName = row.fileName, fileSize = 1, fileSource = CryptoFile(row.fileName, null), fileStatus = CIFileStatus.RcvComplete, fileProtocol = FileProtocol.XFTP) }
        CIImageView(row.preview, file, mediaOf(row.kind), imageProvider = { error("not opened") }, showMenu = showMenu, smallView = false, receiveFile = {})
      }
    }
  }

  private fun mediaOf(kind: String): CIMedia = when (kind) {
    "screenshot 1179 x 2556 PNG" -> CIMedia(1179, 2556, CIMediaSize.File)
    "photo 4032 x 3024 JPEG" -> CIMedia(4032, 3024, CIMediaSize.File)
    "link preview" -> CIMedia(450, 236, CIMediaSize.Preview)
    else -> CIMedia(1600, 1200, CIMediaSize.File)
  }

  private fun photo(width: Int, height: Int, seed: Int): Bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { bitmap ->
    val random = Random(seed)
    Canvas(bitmap).apply {
      drawPaint(Paint().apply { shader = LinearGradient(0f, 0f, width.toFloat(), height.toFloat(), Color.rgb(random.nextInt(256), 90, 160), Color.rgb(230, random.nextInt(256), 90), Shader.TileMode.CLAMP) })
      val paint = Paint()
      repeat(400) {
        paint.color = Color.rgb(random.nextInt(256), random.nextInt(256), random.nextInt(256))
        val x = random.nextInt(width).toFloat()
        val y = random.nextInt(height).toFloat()
        drawOval(x, y, x + random.nextInt(width / 40, width / 4), y + random.nextInt(height / 40, height / 4), paint)
      }
    }
  }

  private fun screenshot(width: Int, height: Int, seed: Int): Bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { bitmap ->
    val random = Random(seed)
    Canvas(bitmap).apply {
      drawColor(Color.WHITE)
      val paint = Paint()
      for (y in 40 until height step 48) {
        paint.color = Color.rgb(random.nextInt(128), random.nextInt(128), random.nextInt(128))
        drawRect(30f, y.toFloat(), 30f + random.nextInt(200, width - 60), y + 18f, paint)
      }
    }
  }

  private fun avatar(index: Int): Bitmap = Bitmap.createBitmap(192, 192, Bitmap.Config.ARGB_8888).also { bitmap ->
    val random = Random(1000 + index)
    Canvas(bitmap).apply {
      drawColor(Color.rgb(random.nextInt(256), random.nextInt(256), random.nextInt(256)))
      drawCircle(96f, 80f, 40f, Paint().apply { color = Color.WHITE })
      drawOval(36f, 130f, 156f, 230f, Paint().apply { color = Color.WHITE })
    }
  }

  private fun preview(picture: Bitmap): String {
    val scale = 450f / maxOf(picture.width, picture.height)
    val scaled = Bitmap.createScaledBitmap(picture, maxOf(1, (picture.width * scale).toInt()), maxOf(1, (picture.height * scale).toInt()), true)
    var quality = 80
    var uri = dataUri(scaled, quality)
    while (uri.length > MAX_PREVIEW_CHARACTERS && quality > 10) {
      quality -= 10
      uri = dataUri(scaled, quality)
    }
    scaled.recycle()
    return uri
  }

  private fun dataUri(bitmap: Bitmap, quality: Int): String {
    val bytes = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, quality, it) }.toByteArray()
    return "data:image/jpg;base64," + Base64.encodeToString(bytes, Base64.NO_WRAP)
  }
}
