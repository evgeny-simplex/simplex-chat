package chat.simplex.app

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.ComposeUiTest
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.runComposeUiTest
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.WindowState
import chat.simplex.common.model.*
import chat.simplex.common.platform.appFilesDir
import chat.simplex.common.platform.chatSendCmdRetry
import chat.simplex.common.simplexWindowState
import chat.simplex.common.ui.theme.SimpleXTheme
import chat.simplex.common.views.chat.ProviderMedia
import chat.simplex.common.views.chat.item.CIVideoView
import chat.simplex.common.views.chat.item.FramedItemView
import chat.simplex.common.views.chat.item.LocalTerminalLayout
import chat.simplex.common.views.chat.providerForGallery
import chat.simplex.common.views.chatlist.ChatPreviewView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.jsonObject
import org.jetbrains.skia.Bitmap
import org.junit.BeforeClass
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.test.*

@OptIn(ExperimentalTestApi::class)
class VideoMediaTest {
  private val sendCmd = chatSendCmdRetry
  private val requests = mutableListOf<String>()
  private val unrecorded = mutableListOf<String>()
  private lateinit var core: FakeCoreImages

  @BeforeTest
  fun setUp() {
    simplexWindowState.windowState = WindowState(size = DpSize(800.dp, 800.dp))
    core = FakeCoreImages().install()
    ChatModel.currentUser.value = User.sampleData
    ChatController.mediaReads.clear()
    val commands = recordedCommands("files/received-video") + recordedCommands("files/read-media")
    chatSendCmdRetry = { _, cmd, _ ->
      synchronized(requests) { requests += cmd }
      commands[cmd]?.toString() ?: unrecordedRequest(cmd)
    }
  }

  @AfterTest
  fun tearDown() {
    runBlocking {
      ChatController.mediaReadLock.withLock {}
      withContext(Dispatchers.Main) {}
    }
    core.restore()
    ChatModel.chatId.value = null
    ChatModel.chatsContext.chats.value.clear()
    ChatModel.chatsContext.chatItems.value.clear()
    ChatModel.currentUser.value = null
    ChatController.mediaReads.clear()
    chatSendCmdRetry = sendCmd
    assertEquals(listOf(), unrecorded.toList(), "requests without recorded responses")
  }

  @Test
  fun readMediaPutsTheVideoShapeAndLengthInTheListedItem() = runBlocking {
    val (chat, item) = receivedVideo()
    assertNull(item.file?.fileMedia)
    withContext(Dispatchers.Main) { ChatModel.chatsContext.addChat(chat) }
    assertNotNull(ChatController.readMedia(null, assertNotNull(item.file).fileId)).join()
    val listed = ChatModel.chatsContext.chats.value.single().chatItems.single()
    assertEquals(item.id, listed.id)
    assertEquals(FileMedia.Video(320, 240, 2), listed.file?.fileMedia)
  }

  @Test
  fun readOfAnItemNotLoadedInTheOpenChatAddsNothing() = runBlocking {
    val (chat, item) = receivedVideo()
    val later = item.copy(meta = item.meta.copy(itemId = item.id + 100))
    openChat(chat, later)
    assertNotNull(ChatController.readMedia(null, assertNotNull(item.file).fileId)).join()
    withContext(Dispatchers.Main) {}
    assertEquals(listOf(later.id), ChatModel.chatsContext.chatItems.value.map { it.id })
    assertEquals(listOf(later.id), ChatModel.chatsContext.chats.value.single().chatItems.map { it.id })
  }

  @Test
  fun readChangesOnlyTheMediaOfTheLoadedItem() = runBlocking {
    val (chat, item) = receivedVideo()
    val edited = item.copy(meta = item.meta.copy(itemEdited = true))
    openChat(chat, edited)
    assertNotNull(ChatController.readMedia(null, assertNotNull(item.file).fileId)).join()
    withContext(Dispatchers.Main) {}
    for (shown in listOf(ChatModel.chatsContext.chatItems.value.single(), ChatModel.chatsContext.chats.value.single().chatItems.single())) {
      assertEquals(item.id, shown.id)
      assertTrue(shown.meta.itemEdited)
      assertEquals(FileMedia.Video(320, 240, 2), shown.file?.fileMedia)
    }
  }

  @Test
  fun recordedReadsHaveTheShapeOfEachVideo() {
    assertEquals(FileMedia.Video(320, 240, 2), readItem(1).file?.fileMedia)
    assertEquals(FileMedia.Video(240, 320, 2), readItem(2).file?.fileMedia)
    assertEquals(FileMedia.File, readItem(6).file?.fileMedia)
  }

  @Test
  fun videoIsShownInTheShapeAndLengthThatTheCoreRead() = runComposeUiTest {
    val (chat, item) = receivedVideo()
    val shown = mutableStateOf(item)
    val placed = mutableMapOf<String, Placed>()
    setContent { Box(Modifier.record(placed, "video")) { VideoItem(chat, shown.value) } }
    assertShown(placed, 1f, "00:09")
    shown.value = readItem(1)
    assertShown(placed, 0.75f, "00:02")
    shown.value = readItem(2)
    assertShown(placed, 4f / 3f, "00:02")
  }

  @Test
  fun videoWithoutAStatedLengthShowsNone() = runComposeUiTest {
    val (chat, _) = receivedVideo()
    val read = readItem(1)
    val placed = mutableMapOf<String, Placed>()
    setContent { Box(Modifier.record(placed, "video")) { VideoItem(chat, read.copy(file = read.file?.copy(fileMedia = FileMedia.Video(320, 240, null)))) } }
    assertShape(placed, 0.75f)
    onNodeWithText("00:09").assertDoesNotExist()
    onNodeWithText("00:00").assertDoesNotExist()
  }

  @Test
  fun videoShownAsAFileKeepsTheSenderShapeAndLength() = runComposeUiTest {
    val (chat, _) = receivedVideo()
    val placed = mutableMapOf<String, Placed>()
    setContent { Box(Modifier.record(placed, "video")) { VideoItem(chat, readItem(6)) } }
    assertShown(placed, 1f, "00:09")
  }

  @Test
  fun videoReadAsAFileShowsAsAFileItem() {
    for (terminal in listOf(false, true)) {
      assertTrue(renderedItem(readItem(6), terminal).contentEquals(renderedItem(fileMessage(readItem(6)), terminal)), "terminal $terminal")
      assertFalse(renderedItem(readItem(1), terminal).contentEquals(renderedItem(fileMessage(readItem(1)), terminal)), "terminal $terminal")
    }
  }

  @Test
  fun videoReadAsAFileShowsAsAFileInTheChatList() {
    val (chat, _) = receivedVideo()
    assertTrue(renderedRow(chat, readItem(6)).contentEquals(renderedRow(chat, fileMessage(readItem(6)))))
    assertFalse(renderedRow(chat, readItem(1)).contentEquals(renderedRow(chat, fileMessage(readItem(1)))))
  }

  @Test
  fun videoReadAsAFileIsLeftOutOfTheGallery() {
    withLoadedFiles(listOf(readItem(1), readItem(6))) { items ->
      val gallery = providerForGallery(items, items.first().id) {}
      assertIs<ProviderMedia.Video>(gallery.getMedia(gallery.initialIndex))
      assertNull(gallery.getMedia(gallery.initialIndex + 1))
    }
  }

  @Test
  fun mediaOfAFileIsReadOnceInARun() = runBlocking {
    chatSendCmdRetry = { _, cmd, _ ->
      synchronized(requests) { requests += cmd }
      """{"error": {"type": "error", "errorType": {"type": "fileNotReceived", "fileId": 1}}}"""
    }
    assertNotNull(ChatController.readMedia(null, 1)).join()
    assertNull(ChatController.readMedia(null, 1))
    assertNotNull(ChatController.readMedia(null, 2)).join()
    assertNull(ChatController.readMedia(null, 2))
    assertEquals(listOf("/_read media 1", "/_read media 2"), synchronized(requests) { requests.toList() })
  }

  @Test
  fun mediaIsReadOneFileAtATime() = runBlocking {
    val started = CountDownLatch(1)
    val release = CountDownLatch(1)
    val recorded = chatSendCmdRetry
    chatSendCmdRetry = { rh, cmd, retry ->
      val response = recorded(rh, cmd, retry)
      if (cmd == "/_read media 1") {
        started.countDown()
        release.await(5, TimeUnit.SECONDS)
      }
      response
    }
    val first = assertNotNull(ChatController.readMedia(null, 1))
    assertTrue(started.await(5, TimeUnit.SECONDS))
    val second = assertNotNull(ChatController.readMedia(null, 2))
    Thread.sleep(200)
    assertEquals(listOf("/_read media 1"), synchronized(requests) { requests.toList() })
    release.countDown()
    first.join()
    second.join()
    assertEquals(listOf("/_read media 1", "/_read media 2"), synchronized(requests) { requests.toList() })
  }

  @Test
  fun downloadedVideoWithoutMediaIsRead() = runComposeUiTest {
    val (chat, item) = receivedVideo()
    synchronized(requests) { requests.clear() }
    setContent { VideoItem(chat, item) }
    waitUntil(timeoutMillis = 5_000) { synchronized(requests) { requests.isNotEmpty() } }
    runBlocking { ChatController.mediaReadLock.withLock {} }
    assertEquals(listOf("/_read media 1"), synchronized(requests) { requests.toList() })
  }

  @Test
  fun sentVideoWithoutMediaIsRead() = runComposeUiTest {
    val (chat, item) = receivedVideo()
    synchronized(requests) { requests.clear() }
    setContent { VideoItem(chat, item.copy(chatDir = CIDirection.DirectSnd(), file = item.file?.copy(fileStatus = CIFileStatus.SndComplete))) }
    waitUntil(timeoutMillis = 5_000) { synchronized(requests) { requests.isNotEmpty() } }
    runBlocking { ChatController.mediaReadLock.withLock {} }
    assertEquals(listOf("/_read media 1"), synchronized(requests) { requests.toList() })
  }

  @Test
  fun videoWithMediaOrNotDownloadedIsNotRead() = runComposeUiTest {
    val (chat, item) = receivedVideo()
    synchronized(requests) { requests.clear() }
    setContent {
      VideoItem(chat, readItem(1))
      VideoItem(chat, readItem(6))
      VideoItem(chat, item.copy(file = item.file?.copy(fileStatus = CIFileStatus.RcvInvitation)))
    }
    waitForIdle()
    runBlocking { ChatController.mediaReadLock.withLock {} }
    assertEquals(listOf(), synchronized(requests) { requests.toList() })
  }

  companion object {
    @JvmStatic
    @BeforeClass
    fun dropCoreCallsOfEarlierClasses() {
      val leaked = runCatching { runComposeUiTest {} }.exceptionOrNull()
      assertTrue(leaked == null || leaked.suppressed.all { it is UnsatisfiedLinkError }, leaked?.stackTraceToString())
    }
  }

  @androidx.compose.runtime.Composable
  private fun VideoItem(chat: Chat, item: ChatItem) {
    val content = item.content.msgContent as MsgContent.MCVideo
    CIVideoView(content.image, content.duration, item.file, { providerForGallery(chat.chatItems, item.id) {} }, mutableStateOf(false), receiveFile = {})
  }

  private fun renderedItem(item: ChatItem, terminal: Boolean): ByteArray =
    rendered(402, 800) {
      CompositionLocalProvider(LocalTerminalLayout provides terminal) {
        FramedItemView(
          ChatModel.ChatsContext(secondaryContextFilter = null), Chat.sampleData, item, imageProvider = { error("not opened") },
          linkMode = SimplexLinkMode.DESCRIPTION, showViaProxy = false, showMenu = mutableStateOf(false), showTimestamp = true,
          tailVisible = true, receiveFile = {}, scrollToItemId = mutableStateOf(null)
        )
      }
    }

  private fun renderedRow(chat: Chat, item: ChatItem): ByteArray =
    rendered(402, 150) {
      ChatPreviewView(chat.copy(chatItems = listOf(item)), true, null, null, "", disabled = false, linkMode = SimplexLinkMode.DESCRIPTION, inProgress = false, progressByTimeout = false, {})
    }

  private fun rendered(width: Int, height: Int, content: @androidx.compose.runtime.Composable () -> Unit): ByteArray =
    assertNotNull(Bitmap.makeFromImage(renderScene(width = width, height = height) { SimpleXTheme { content() } }).readPixels())

  private fun fileMessage(item: ChatItem): ChatItem =
    item.copy(content = CIContent.RcvMsgContent(MsgContent.MCFile(item.content.text)))

  private fun withLoadedFiles(items: List<ChatItem>, block: (List<ChatItem>) -> Unit) {
    val files = items.map { File(appFilesDir, "video-media-test-${UUID.randomUUID()}-${assertNotNull(it.file).fileName}") }
    try {
      appFilesDir.mkdirs()
      items.zip(files) { item, file -> file.writeBytes(ByteArray(assertNotNull(item.file).fileSize.toInt())) }
      block(items.zip(files) { item, file -> item.copy(file = item.file?.copy(fileSource = CryptoFile(file.name, null))) })
    } finally {
      files.forEach { it.delete() }
    }
  }

  private fun ComposeUiTest.assertShown(placed: Map<String, Placed>, ratio: Float, duration: String) {
    assertShape(placed, ratio)
    onNodeWithText(duration).assertExists()
  }

  private fun ComposeUiTest.assertShape(placed: Map<String, Placed>, ratio: Float) {
    runCatching { waitUntil(timeoutMillis = 5_000) { placed["video"]?.let { abs(it.height.toFloat() / it.width - ratio) < 0.02f } == true } }
    val video = assertNotNull(placed["video"])
    assertEquals(ratio, video.height.toFloat() / video.width, 0.02f)
  }

  private suspend fun openChat(chat: Chat, loaded: ChatItem) = withContext(Dispatchers.Main) {
    ChatModel.chatsContext.addChat(chat.copy(chatItems = listOf(loaded)))
    ChatModel.chatId.value = chat.id
    ChatModel.chatsContext.chatItems.value.add(loaded)
  }

  private fun receivedVideo(): Pair<Chat, ChatItem> {
    val (chat, _) = assertNotNull(runBlocking { ChatController.apiGetChat(null, ChatType.Direct, 2, null, pagination = ChatPagination.Last(1)) })
    return chat to chat.chatItems.last()
  }

  private fun readItem(fileId: Long): ChatItem {
    val response = assertNotNull(recordedCommands("files/read-media")["/_read media $fileId"], "no recorded read of file $fileId")
    val result = assertIs<API.Result>(json.decodeFromString<API>(response.toString())).res
    return assertIs<CR.MediaRead>(result).chatItem.chatItem
  }

  private fun recordedCommands(fixture: String): Map<String, JsonElement> =
    Json.parseToJsonElement(fixtureText(fixture)).jsonObject.getValue("commands").jsonObject

  private fun unrecordedRequest(request: String): String {
    synchronized(unrecorded) { unrecorded += request }
    return "{}"
  }
}
