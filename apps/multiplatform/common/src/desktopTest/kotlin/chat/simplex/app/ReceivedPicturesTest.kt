package chat.simplex.app

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.*
import androidx.compose.ui.unit.IntSize
import chat.simplex.common.model.CIFile
import chat.simplex.common.model.CIFileStatus
import chat.simplex.common.model.CryptoFile
import chat.simplex.common.model.FileProtocol
import chat.simplex.common.platform.*
import chat.simplex.common.views.helpers.clearImageCaches
import chat.simplex.common.views.helpers.getLoadedImage
import kotlinx.coroutines.runBlocking
import java.io.File
import java.util.UUID
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull

class ReceivedPicturesTest {
  private val open = chatImageOpen
  private val nextFrame = chatImageNextFrame
  private val close = chatImageClose
  private val opened = mutableListOf<String>()
  private val boxes = mutableListOf<IntSize>()
  private var closed = 0
  private var status: (String) -> Int = { 0 }
  private var headerStatus: ((String) -> Int)? = null
  private var size = IntSize(2, 1)
  private var frameResult = 0
  private val scope = PictureScope()

  @BeforeTest
  fun fakeCore() {
    chatImageOpen = { source, _, _, _, maxWidth, maxHeight, info ->
      opened += source
      boxes += IntSize(maxWidth, maxHeight)
      val s = (if (maxWidth == 0 && maxHeight == 0) headerStatus else null)?.invoke(source) ?: status(source)
      intArrayOf(s, if (maxWidth == 0) size.width else 2, if (maxHeight == 0) size.height else 1, if (s == 4) 2 else 1, 0, 0, 0).copyInto(info)
      if (s in listOf(0, 3, 4)) 1L else 0L
    }
    chatImageNextFrame = { _, frame ->
      Canvas(frame).drawRect(Rect(0f, 0f, 2f, 1f), Paint().apply { color = Color.Magenta })
      frameResult
    }
    chatImageClose = { closed++ }
  }

  @AfterTest
  fun restoreCore() {
    chatImageOpen = open
    chatImageNextFrame = nextFrame
    chatImageClose = close
    clearRefusedPictures()
    clearImageCaches()
  }

  @Test
  fun receivedPicturesAreDrawnFromThePixelsOfTheCore() {
    val bitmap = base64ToBitmap(dataUri(), scope)
    assertEquals(2 to 1, bitmap.width to bitmap.height)
    assertEquals(Color.Magenta, bitmap.toPixelMap()[1, 0])
    assertEquals(1, closed)
  }

  @Test
  fun aRefusedPictureShowsThePlaceholderAndIsNotOpenedAgainUntilTheSystemWakes() {
    status = { 2 }
    val uri = dataUri()
    assertEquals(64, base64ToBitmap(uri, scope).width)
    assertEquals(64, base64ToBitmap(uri, scope).width)
    assertEquals(listOf(uri), opened)
    clearRefusedPictures()
    base64ToBitmap(uri, scope)
    assertEquals(listOf(uri, uri), opened)
  }

  @Test
  fun aRefusalIsKeptOnlyInTheScopeOfItsChatUntilTheChatOpensAgainOrTheAppReturns() {
    status = { 2 }
    val uri = dataUri()
    base64ToBitmap(uri, scope)
    base64ToBitmap(uri, scope)
    assertEquals(listOf(uri), opened)
    base64ToBitmap(uri, PictureScope())
    assertEquals(listOf(uri, uri), opened)
    base64ToBitmap(uri, scope)
    assertEquals(listOf(uri, uri), opened)
    clearRefusedPictures()
    base64ToBitmap(uri, scope)
    assertEquals(listOf(uri, uri, uri), opened)
  }

  @Test
  fun aPictureInAFormatTheCoreDoesNotDecodeIsKeptAsRefused() {
    status = { 1 }
    val uri = dataUri()
    assertEquals(64, base64ToBitmap(uri, scope).width)
    base64ToBitmap(uri, scope)
    assertEquals(listOf(uri), opened)
  }

  @Test
  fun aFailureOtherThanThePicturesIsNotKept() {
    status = { 5 }
    val uri = dataUri()
    assertEquals(64, base64ToBitmap(uri, scope).width)
    base64ToBitmap(uri, scope)
    assertEquals(listOf(uri, uri), opened)
  }

  @Test
  fun aPictureWhoseFrameTheCoreRefusesIsKeptAsRefused() {
    frameResult = -1
    val uri = dataUri()
    assertEquals(64, base64ToBitmap(uri, scope).width)
    base64ToBitmap(uri, scope)
    assertEquals(listOf(uri), opened)
  }

  @Test
  fun aFrameThatFailedOtherThanByThePictureIsNotKept() {
    frameResult = -2
    val uri = dataUri()
    assertEquals(64, base64ToBitmap(uri, scope).width)
    base64ToBitmap(uri, scope)
    assertEquals(listOf(uri, uri), opened)
  }

  @Test
  fun aRefusalDuringADecodeAcrossAWakeIsNotKept() {
    status = { clearRefusedPictures(); 2 }
    val uri = dataUri()
    base64ToBitmap(uri, scope)
    base64ToBitmap(uri, scope)
    assertEquals(listOf(uri, uri), opened)
  }

  @Test
  fun aChatFileIsDrawnFromTheCoreAndARefusedOneIsNotOpenedAgain() = withChatFile { file, path ->
    val (bitmap, animated) = assertNotNull(runBlocking { getLoadedImage(file, landscape, scope) })
    assertEquals(Color.Magenta, bitmap.toPixelMap()[0, 0])
    assertEquals(false, animated)
    clearImageCaches()
    status = { 4 }
    assertEquals(true, runBlocking { getLoadedImage(file, landscape, scope) }?.second)
    clearImageCaches()
    status = { 2 }
    assertNull(runBlocking { getLoadedImage(file, landscape, scope) })
    assertNull(runBlocking { getLoadedImage(file, landscape, scope) })
    assertEquals(listOf(path, path, path, path), opened)
  }

  @Test
  fun aChatPictureIsReducedFromItsReadSizeByThePowerOfTwoOfMastersDecode() {
    fun box(width: Int, height: Int): IntSize = withChatFile { file, _ ->
      size = IntSize(width, height)
      boxes.clear()
      runBlocking { getLoadedImage(file, landscape, scope) }
      clearImageCaches()
      runBlocking { getLoadedImage(file, landscape, scope) }
      assertEquals(IntSize(0, 0), boxes.first())
      assertEquals(1, boxes.count { it == IntSize(0, 0) })
      boxes.last()
    }
    assertEquals(IntSize(2016, 1512), box(4032, 3024))
    assertEquals(IntSize(1512, 2016), box(3024, 4032))
    assertEquals(IntSize(1600, 1200), box(1600, 1200))
    assertEquals(IntSize(1179, 2556), box(1179, 2556))
    assertEquals(IntSize(2000, 1000), box(2000, 1000))
    assertEquals(IntSize(2000, 1000), box(4000, 2000))
    assertEquals(IntSize(1080, 1080), box(4320, 4320))
    assertEquals(IntSize(1001, 1001), box(4001, 4001))
    assertEquals(IntSize(800, 600), box(800, 600))
  }

  @Test
  fun aChatPictureOfAnUnreadSizeCoversTheThumbnailSizeInTheOrientationOfItsPreviewAsMasterDecodesIt() = withChatFile { file, _ ->
    headerStatus = { 2 }
    runBlocking { getLoadedImage(file, landscape, scope) }
    clearImageCaches()
    runBlocking { getLoadedImage(file, IntSize(1, 2), scope) }
    assertEquals(listOf(IntSize(0, 0), IntSize(16384, 1000), IntSize(1000, 16384)), boxes)
  }

  @Test
  fun aChatPictureRefusedInTheChatIsOpenedAgainAtTheFullScreenSize() = withChatFile { file, path ->
    status = { 2 }
    assertNull(runBlocking { getLoadedImage(file, landscape, scope) })
    assertNull(decodeReceivedPicture(path, path, null, PictureOrigin.Others, sourceBox, scope))
    assertNull(decodeReceivedPicture(path, path, null, PictureOrigin.Others, sourceBox, scope))
    assertEquals(listOf(IntSize(0, 0), IntSize(16384, 1000), sourceBox), boxes)
  }

  private val landscape = IntSize(2, 1)

  private fun dataUri(): String = "data:image/png;base64,${UUID.randomUUID()}"

  private fun <T> withChatFile(test: (CIFile, String) -> T): T {
    val name = "picture-${UUID.randomUUID()}.png"
    val file = File(getAppFilePath(name)).also { it.parentFile.mkdirs(); it.writeBytes(byteArrayOf(1)) }
    try {
      return test(CIFile(fileId = 1, fileName = name, fileSize = 1, fileSource = CryptoFile(name, null), fileStatus = CIFileStatus.RcvComplete, fileProtocol = FileProtocol.XFTP), file.path)
    } finally {
      file.delete()
    }
  }
}
