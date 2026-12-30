package chat.simplex.app

import androidx.compose.material.ModalBottomSheetValue
import androidx.compose.material.rememberModalBottomSheetState
import androidx.compose.runtime.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.test.ComposeUiTest
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasScrollToKeyAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.performMouseInput
import androidx.compose.ui.test.performScrollToKey
import androidx.compose.ui.test.rightClick
import androidx.compose.ui.test.runComposeUiTest
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.WindowState
import chat.simplex.common.model.*
import chat.simplex.common.model.ChatController.appPrefs
import chat.simplex.common.platform.LogLevel
import chat.simplex.common.platform.ntfManager
import chat.simplex.common.simplexWindowState
import chat.simplex.common.ui.theme.SimpleXTheme
import chat.simplex.common.views.chat.*
import chat.simplex.common.views.chat.item.*
import chat.simplex.common.views.helpers.AppBarHandler
import chat.simplex.common.views.helpers.AppBarHeight
import chat.simplex.common.views.helpers.AttachmentOption
import chat.simplex.common.views.helpers.LocalAppBarHandler
import chat.simplex.common.views.helpers.ParsedFormattedText
import chat.simplex.common.views.helpers.rememberAppBarHandler
import kotlinx.datetime.Instant
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Rule
import org.junit.rules.Timeout
import java.io.ByteArrayOutputStream
import java.io.PrintStream
import kotlin.math.abs
import kotlin.test.*

@OptIn(ExperimentalTestApi::class)
class ReadMoreStuckTest {
  @get:Rule
  val timeout: Timeout = Timeout.seconds(900)

  private val developerTools = appPrefs.developerTools.get()
  private val logLevel = appPrefs.logLevel.get()
  private val out = System.out
  private val log = ByteArrayOutputStream()
  private val attempts = mutableListOf<Attempt>()
  private val base = Instant.parse("2026-12-01T10:00:00Z").toEpochMilliseconds()

  private class Attempt(val layout: ChatLayoutMode, val label: String, val id: Long, val expected: Boolean, val opened: Boolean, val note: String, val trace: String)

  @BeforeTest
  fun setUp() {
    System.setOut(PrintStream(log, true))
    appPrefs.developerTools.set(true)
    appPrefs.logLevel.set(LogLevel.DEBUG)
    ntfManager = recordingNtfManager {}
    simplexWindowState.windowFocused.value = false
    ChatModel.currentUser.value = User.sampleData
    ChatModel.users.add(UserInfo(User.sampleData, 0))
  }

  @AfterTest
  fun tearDown() {
    System.setOut(out)
    appPrefs.developerTools.set(developerTools)
    appPrefs.logLevel.set(logLevel)
    ChatModel.chatsContext.chats.value.clear()
    ChatModel.chatsContext.chatItems.value.clear()
    ChatModel.chatsContext.chatState.clear()
    ChatModel.chatId.value = null
    ChatModel.currentUser.value = null
    ChatModel.users.clear()
    simplexWindowState.windowFocused.value = true
  }

  @Test
  fun readMoreOpensInTheConditionsOfSessionGroups() {
    for (layout in listOf(ChatLayoutMode.Classic, ChatLayoutMode.Terminal)) runComposeUiTest { session(layout) }
    for (layout in listOf(ChatLayoutMode.Classic, ChatLayoutMode.Terminal)) runComposeUiTest { sessionGroup(layout) }
    for (layout in listOf(ChatLayoutMode.Classic, ChatLayoutMode.Terminal)) runComposeUiTest { sessionLikeApp(layout) }
    val failed = attempts.filter { it.opened != it.expected }
    val results = attempts.joinToString("\n") { "RM RESULT ${it.layout::class.simpleName} ${it.label} item=${it.id} expected=${it.expected} opened=${it.opened} ${it.note}" }
    val traced = attempts.filter { it.opened != it.expected || it.label.contains("between hover and press") }
    fail(
      "attempts ${attempts.size}, not as expected ${failed.size}\n$results\n\n" +
        traced.joinToString("\n\n") { "TRACE ${it.layout::class.simpleName} ${it.label} item=${it.id}: expected opened=${it.expected}, was ${it.opened} ${it.note}\n${relevant(it.trace, it.id)}" }
    )
  }

  private fun ComposeUiTest.session(layout: ChatLayoutMode) {
    val info = chatInfo(recordedEvents()[0]) as ChatInfo.Group
    val other = info.copy(groupInfo = info.groupInfo.copy(groupId = 2))
    val itemsA = (1001L..1030L).map { long(it) }
    val itemsB = (2001L..2005L).map { long(it) }
    val chat = mutableStateOf<Chat?>(null)
    show(layout, chat)
    showChat(chat, info, itemsA)

    attempt(layout, "newest", 1030)
    attempt(layout, "second newest", 1029)

    repeat(6) { wheel(-5f) }
    repeat(6) { wheel(5f) }
    attempt(layout, "after wheel scrolls", 1028)

    scrollTo(1005)
    attempt(layout, "after a jump up", 1005)
    scrollTo(1027)
    attempt(layout, "after a jump back", 1027)

    val liveId = 1031L
    runOnIdle { ChatModel.chatsContext.addToChatItems(long(liveId, lines = 5, live = true)) }
    waitForIdle()
    for (lines in 6..40) {
      runOnIdle { replace(long(liveId, lines = lines, live = true)) }
      mainClock.advanceTimeBy(100)
    }
    waitForIdle()
    var liveLines = 40
    attempt(layout, "live message growing", liveId) {
      liveLines++
      runOnIdle { replace(long(liveId, lines = liveLines, live = true)) }
      mainClock.advanceTimeBy(100)
    }

    var edits = 0
    attempt(layout, "edited message", 1026) {
      edits++
      runOnIdle { replace(long(1026, edit = edits)) }
      mainClock.advanceTimeBy(100)
    }
    attempt(layout, "below an edited live message", 1025) {
      liveLines++
      runOnIdle { replace(long(liveId, lines = liveLines, live = true)) }
      mainClock.advanceTimeBy(100)
    }

    moveToEnd(1020, 1)
    attempt(layout, "moved to the end", 1020)
    moveToEnd(1019, 1)
    moveToEnd(1019, 2)
    attempt(layout, "moved to the end twice", 1019)
    attempt(layout, "moved while the pointer is over another message", 1018) { moveToEnd(1015, 1) }

    runOnIdle {
      val gone = ChatModel.chatsContext.chatItems.value.first { it.id == 1017L }
      ChatModel.chatsContext.chatItems.removeAllAndNotify { it.id == gone.id && it.meta.createdAt == gone.meta.createdAt }
      ChatModel.chatsContext.addToChatItems(long(1050, ts = base + 2_000_000))
    }
    waitForIdle()
    attempt(layout, "deleted and posted again", 1050)

    scrollTo(1010)
    for (id in 1060L..1064L) {
      runOnIdle { ChatModel.chatsContext.addToChatItems(short(id)) }
      mainClock.advanceTimeBy(100)
    }
    waitForIdle()
    attempt(layout, "new messages below while scrolled up", 1010)

    showChat(chat, other, itemsB)
    attempt(layout, "another chat", 2005)
    showChat(chat, info, itemsA)
    attempt(layout, "chat opened again", 1030)
    attempt(layout, "chat opened again, older", 1024)

    runOnIdle { chat.value = null; ChatModel.chatId.value = null }
    waitForIdle()
    showChat(chat, info, itemsA)
    attempt(layout, "chat closed and opened", 1023)

    scrollTo(1022)
    selectInBody(1022)
    attempt(layout, "text selected: first click clears it", 1022, expected = false)
    attempt(layout, "text selected: second click", 1022)

    scrollTo(1021)
    msgNode(1021)?.let { m ->
      mainRoot().performMouseInput { rightClick(m.boundsInRoot.topLeft + Offset(20f, 20f)) }
      waitForIdle()
      mark("menu shown: ${onAllNodesWithText("Copy").fetchSemanticsNodes().isNotEmpty()}, roots ${onAllNodes(isRoot()).fetchSemanticsNodes().map { it.boundsInRoot }}")
      clickOutside()
    }
    attempt(layout, "after the message menu", 1021)

    scrollTo(1016)
    readMoreOf(1016)?.let { rm ->
      val at = clickPoint(rm)
      mainRoot().performMouseInput { moveTo(at); press() }
      mainClock.advanceTimeBy(800)
      mainRoot().performMouseInput { release() }
      waitForIdle()
      mark("long press, menu shown: ${onAllNodesWithText("Copy").fetchSemanticsNodes().isNotEmpty()}, roots ${onAllNodes(isRoot()).fetchSemanticsNodes().map { it.boundsInRoot }}")
      clickOutside()
    }
    attempt(layout, "after a long press on Read more", 1016)
  }

  private fun ComposeUiTest.sessionGroup(layout: ChatLayoutMode) {
    val info = withCommands(chatInfo(recordedEvents()[0]) as ChatInfo.Group)
    val (codeText, codeParsed) = recordedMarkdown().entries.single()
    markers[3200] = "100" + "x".repeat(20)
    val code = ChatItem.getSampleData(3200, CIDirection.GroupRcv(GroupMember.sampleData), Instant.fromEpochMilliseconds(base + 3_100_000), text = codeText, status = CIStatus.RcvRead(), priority = -1)
      .copy(formattedText = codeParsed.formattedText, markdownBlocks = codeParsed.markdownBlocks)
    val items = (3001L..3020L).flatMap { listOf(long(it, lines = 12, priority = -1), step(it + 100, base + it * 1000 + 500)) } + code
    val chat = mutableStateOf<Chat?>(null)
    show(layout, chat)
    showChat(chat, info, items)

    attempt(layout, "code block answer", 3200)
    attempt(layout, "silent text", 3020)

    var stepId = 3500L
    fun addStep() {
      stepId++
      runOnIdle { ChatModel.chatsContext.addToChatItems(step(stepId, base + 3_200_000 + stepId)) }
      mainClock.advanceTimeBy(100)
    }
    val liveId = 3300L
    runOnIdle { ChatModel.chatsContext.addToChatItems(long(liveId, lines = 3, live = true, priority = -1, ts = base + 3_150_000)) }
    waitForIdle()
    var liveLines = 3
    repeat(12) {
      liveLines++
      runOnIdle { replace(long(liveId, lines = liveLines, live = true, priority = -1, ts = base + 3_150_000)) }
      addStep()
    }
    waitForIdle()
    attempt(layout, "silent live text growing, steps below", liveId) {
      liveLines++
      runOnIdle { replace(long(liveId, lines = liveLines, live = true, priority = -1, ts = base + 3_150_000)) }
      addStep()
    }

    val doneId = 3310L
    runOnIdle { ChatModel.chatsContext.addToChatItems(long(doneId, lines = 12, live = true, priority = -1, ts = base + 3_160_000)) }
    waitForIdle()
    runOnIdle { replace(long(doneId, lines = 30, priority = 0, ts = base + 3_160_000)) }
    waitForIdle()
    attempt(layout, "live text completed and marked important", doneId)

    runOnIdle { ChatModel.chatsContext.addToChatItems(long(3400, lines = 12, priority = -1, ts = base + 3_170_000)) }
    repeat(5) { addStep() }
    waitForIdle()
    moveToEnd(3400, 1)
    attempt(layout, "agent message moved below the answer", 3400)

    scrollTo(3005)
    repeat(10) { addStep() }
    waitForIdle()
    attempt(layout, "steps below while scrolled up", 3005)

    runOnIdle { ChatModel.chatsContext.addToChatItems(long(3410, lines = 12, priority = -1, ts = base + 3_180_000)) }
    waitForIdle()
    attempt(layout, "a step between press and release at the bottom", 3410, how = Press(beforeRelease = { addStep() }))
    runOnIdle { ChatModel.chatsContext.addToChatItems(long(3411, lines = 12, priority = -1, ts = base + 3_190_000)) }
    waitForIdle()
    attempt(layout, "a step between hover and press at the bottom", 3411, expected = false, how = Press(beforePress = { addStep() }))
    attempt(layout, "the next click after a step between hover and press", 3411)
  }

  private fun ComposeUiTest.sessionLikeApp(layout: ChatLayoutMode) {
    val info = withCommands(chatInfo(recordedEvents()[0]) as ChatInfo.Group)
    val items = (4001L..4015L).map { long(it, lines = 12, priority = -1) } + (4016L..4020L).map { unread(long(it, lines = 12, priority = -1)) }
    val chat = derivedStateOf { ChatModel.chatsContext.chats.value.firstOrNull { it.chatInfo.id == ChatModel.chatId.value } }
    runOnIdle {
      ChatModel.chatsContext.updateChats(listOf(Chat(remoteHostId = null, chatInfo = info, chatItems = listOf(items.last()), chatStats = Chat.ChatStats(unreadCount = 5))))
    }
    show(layout, chat) { ids -> ChatModel.chatId.value?.let { ChatModel.chatsContext.markChatItemsRead(null, it, ids) } }
    runOnIdle {
      ChatModel.chatsContext.chatItems.replaceAll(items)
      ChatModel.chatId.value = info.id
    }
    waitForIdle()
    mainClock.advanceTimeBy(1000)
    waitForIdle()
    mark("unread after the delay: ${ChatModel.chatsContext.chatItems.value.count { it.isRcvNew }}")

    attempt(layout, "app: newest", 4020)
    var stepId = 4500L
    fun arriveStep() {
      stepId++
      runOnIdle { arrive(unread(step(stepId, base + 4_200_000 + stepId))) }
      mainClock.advanceTimeBy(300)
    }
    repeat(4) { arriveStep() }
    waitForIdle()
    attempt(layout, "app: unread steps arriving", 4019) { arriveStep() }

    runOnIdle { moveUnread(4010) }
    attempt(layout, "app: moved to the end unread", 4010)

    runOnIdle { arrive(unread(long(4030, lines = 12, priority = -1, ts = base + 4_300_000))) }
    waitForIdle()
    attempt(layout, "app: press held 300 ms", 4030, how = Press(hold = 300))
    runOnIdle { arrive(unread(long(4031, lines = 12, priority = -1, ts = base + 4_310_000))) }
    waitForIdle()
    attempt(layout, "app: pointer moved 2 px during the press", 4031, how = Press(jitter = true))
    runOnIdle { arrive(unread(long(4032, lines = 12, priority = -1, ts = base + 4_320_000))) }
    waitForIdle()
    attempt(layout, "app: double click", 4032, how = Press(double = true))
    runOnIdle { arrive(unread(long(4033, lines = 12, priority = -1, ts = base + 4_330_000))) }
    waitForIdle()
    attempt(layout, "app: unread step between press and release at the bottom", 4033, how = Press(beforeRelease = { arriveStep() }))
    runOnIdle { arrive(unread(long(4034, lines = 12, priority = -1, ts = base + 4_340_000))) }
    waitForIdle()
    attempt(layout, "app: unread step between hover and press at the bottom", 4034, expected = false, how = Press(beforePress = { arriveStep() }))
    attempt(layout, "app: the next click after a step between hover and press", 4034)
    repeat(3) { arriveStep() }
    runOnIdle { moveUnread(4005) }
    repeat(3) { arriveStep() }
    waitForIdle()
    attempt(layout, "app: moved unread, then steps", 4005)
    attempt(layout, "app: older read text after all that", 4002)
  }

  private fun unread(item: ChatItem): ChatItem = item.copy(meta = item.meta.copy(itemStatus = CIStatus.RcvNew()))

  private fun preview(item: ChatItem) {
    val chats = ChatModel.chatsContext.chats.value
    val i = chats.indexOfFirst { it.chatInfo.id == ChatModel.chatId.value }
    if (i >= 0) chats[i] = chats[i].copy(chatItems = listOf(item), chatStats = chats[i].chatStats.copy(unreadCount = chats[i].chatStats.unreadCount + 1))
  }

  private fun arrive(item: ChatItem) {
    preview(item)
    ChatModel.chatsContext.addToChatItems(item)
  }

  private fun moveUnread(id: Long) {
    val prev = ChatModel.chatsContext.chatItems.value.first { it.id == id }
    val moved = unread(prev.copy(meta = prev.meta.copy(itemTs = Instant.fromEpochMilliseconds(base + 5_000_000 + id))))
    preview(moved)
    ChatModel.chatsContext.chatItems.removeAllAndNotify { it.id == id }
    ChatModel.chatsContext.addToChatItems(moved)
    mark("moved $id to the end, unread")
  }

  private fun ComposeUiTest.show(layout: ChatLayoutMode, chat: State<Chat?>, markItemsRead: (List<Long>) -> Unit = { _ -> }) {
    val selection = SelectionManager()
    simplexWindowState.windowState = WindowState(size = DpSize(1024.dp, 768.dp))
    setContent {
      SimpleXTheme {
        AppBarHandler.appBarMaxHeightPx = with(LocalDensity.current) { AppBarHeight.roundToPx() }
        CompositionLocalProvider(
          LocalAppBarHandler provides rememberAppBarHandler(),
          LocalSelectionManager provides selection,
          LocalChatLayout provides layout
        ) {
          ChatOf(chat, markItemsRead)
        }
      }
    }
  }

  private fun ComposeUiTest.showChat(chat: MutableState<Chat?>, c: ChatInfo, items: List<ChatItem>) {
    runOnIdle {
      ChatModel.chatsContext.chatItems.replaceAll(items)
      ChatModel.chatId.value = c.id
      chat.value = Chat.sampleData.copy(chatInfo = c)
    }
    waitForIdle()
  }

  private fun ComposeUiTest.mainRoot(): SemanticsNodeInteraction = onAllNodes(isRoot())[0]

  private fun ComposeUiTest.clickOutside() {
    val right = mainRoot().fetchSemanticsNode().boundsInRoot.right
    mainRoot().performMouseInput { click(Offset(right - 30f, 200f)) }
    waitForIdle()
    mark("clicked outside, roots ${onAllNodes(isRoot()).fetchSemanticsNodes().size}")
  }

  private class Press(val hold: Long = 0, val jitter: Boolean = false, val double: Boolean = false, val beforePress: (() -> Unit)? = null, val beforeRelease: (() -> Unit)? = null)

  private fun ComposeUiTest.attempt(
    layout: ChatLayoutMode, label: String, id: Long, expected: Boolean = true,
    how: Press = Press(), during: (() -> Unit)? = null
  ) {
    scrollTo(id)
    val first = click(layout, label, id, expected, how, during)
    if (first || !expected) return
    for (k in 1..3) {
      if (click(layout, "$label, repeat $k", id, true, how, during)) return
    }
  }

  private fun ComposeUiTest.click(layout: ChatLayoutMode, label: String, id: Long, expected: Boolean, how: Press, during: (() -> Unit)?): Boolean {
    val from = log.size()
    mark("click '$label' item=$id")
    val rm = readMoreOf(id)
    if (rm == null) {
      attempts += Attempt(layout, label, id, expected, opened = false, note = "no Read more below the message: ${positions(id)}", trace = String(log.toByteArray(), from, log.size() - from))
      return false
    }
    val at = clickPoint(rm)
    mark("hover $at, Read more ${rm.boundsInRoot}")
    mainRoot().performMouseInput { moveTo(at) }
    waitForIdle()
    during?.invoke()
    how.beforePress?.invoke()
    mark("press")
    mainRoot().performMouseInput { press() }
    if (how.hold > 0) mainClock.advanceTimeBy(how.hold)
    if (how.jitter) mainRoot().performMouseInput { moveBy(Offset(2f, 1f)) }
    during?.invoke()
    how.beforeRelease?.invoke()
    mark("release")
    mainRoot().performMouseInput { release() }
    if (how.double) {
      mark("second click")
      mainRoot().performMouseInput { press(); release() }
    }
    waitForIdle()
    val opened = readMoreOf(id) == null
    mark("opened=$opened ${positions(id)}")
    attempts += Attempt(layout, label, id, expected, opened, note = "at $at", trace = String(log.toByteArray(), from, log.size() - from))
    return opened
  }

  private fun ComposeUiTest.selectInBody(id: Long) {
    val m = msgNode(id) ?: return
    val start = m.boundsInRoot.topLeft + Offset(30f, 30f)
    mainRoot().performMouseInput {
      moveTo(start)
      press()
      moveTo(start + Offset(20f, 10f))
      moveTo(start + Offset(60f, 40f))
      moveTo(start + Offset(120f, 60f))
      release()
    }
    waitForIdle()
    mark("selection made")
  }

  private fun ComposeUiTest.wheel(delta: Float) {
    val root = mainRoot().fetchSemanticsNode().boundsInRoot
    mainRoot().performMouseInput { moveTo(root.center); scroll(delta) }
    waitForIdle()
  }

  private fun ComposeUiTest.scrollTo(id: Long) {
    val item = ChatModel.chatsContext.chatItems.value.firstOrNull { it.id == id } ?: return
    onAllNodes(hasScrollToKeyAction())[0].performScrollToKey(keyForItem(item))
    waitForIdle()
  }

  private fun ComposeUiTest.moveToEnd(id: Long, step: Int) {
    runOnIdle {
      val prev = ChatModel.chatsContext.chatItems.value.first { it.id == id }
      val moved = prev.copy(meta = prev.meta.copy(itemTs = Instant.fromEpochMilliseconds(base + 3_000_000 + id * 10 + step)))
      ChatModel.chatsContext.chatItems.removeAllAndNotify { it.id == id }
      ChatModel.chatsContext.addToChatItems(moved)
    }
    waitForIdle()
    mark("moved $id to the end")
  }

  private fun replace(item: ChatItem) {
    val items = ChatModel.chatsContext.chatItems.value
    val i = items.indexOfFirst { it.id == item.id }
    if (i >= 0) items[i] = item
  }

  private fun long(id: Long, lines: Int = 40, live: Boolean = false, edit: Int = 0, priority: Int? = null, ts: Long = base + id * 1000): ChatItem =
    ChatItem.getSampleData(
      id, CIDirection.GroupRcv(GroupMember.sampleData), Instant.fromEpochMilliseconds(ts),
      text = (1..lines).joinToString("\n") { "msg-$id: line $it" + if (edit > 0) " edit $edit" else "" },
      status = CIStatus.RcvRead(), itemLive = live, itemEdited = edit > 0, priority = priority
    )

  private fun short(id: Long): ChatItem =
    ChatItem.getSampleData(id, CIDirection.GroupRcv(GroupMember.sampleData), Instant.fromEpochMilliseconds(base + id * 1000), text = "short $id", status = CIStatus.RcvRead())

  private fun step(id: Long, ts: Long): ChatItem =
    ChatItem.getSampleData(id, CIDirection.GroupRcv(GroupMember.sampleData), Instant.fromEpochMilliseconds(ts), text = "step $id 2.0 s", status = CIStatus.RcvRead(), priority = -1)

  private fun withCommands(info: ChatInfo.Group): ChatInfo.Group =
    info.copy(groupInfo = info.groupInfo.copy(groupProfile = info.groupInfo.groupProfile.copy(
      groupPreferences = GroupPreferences(commands = listOf(ChatBotCommand.Command("stop", "Stop", null)))
    )))

  private fun recordedMarkdown(): Map<String, ParsedFormattedText> =
    Json.parseToJsonElement(fixtureText("read-more")).jsonObject.getValue("markdown").jsonObject
      .mapValues { (_, parsed) -> json.decodeFromString(ParsedFormattedText.serializer(), parsed.toString()) }

  private val markers = mutableMapOf<Long, String>()

  private fun ComposeUiTest.msgNode(id: Long): SemanticsNode? =
    onAllNodes(hasText(markers[id] ?: "msg-$id:", substring = true) and placed, useUnmergedTree = true).fetchSemanticsNodes().firstOrNull()

  private fun ComposeUiTest.readMoreOf(id: Long): SemanticsNode? {
    val bottom = msgNode(id)?.boundsInRoot?.bottom ?: return null
    return onAllNodes(hasText("Read more", substring = true) and placed, useUnmergedTree = true).fetchSemanticsNodes()
      .filter { abs(it.boundsInRoot.top - bottom) < 8f }
      .minByOrNull { abs(it.boundsInRoot.top - bottom) }
  }

  private fun ComposeUiTest.clickPoint(rm: SemanticsNode): Offset =
    Offset(rm.boundsInRoot.left + with(density) { 4.dp.toPx() }, rm.boundsInRoot.center.y)

  private fun ComposeUiTest.positions(id: Long): String =
    "message ${msgNode(id)?.boundsInRoot}, Read more ${onAllNodes(hasText("Read more", substring = true) and placed, useUnmergedTree = true).fetchSemanticsNodes().map { it.boundsInRoot.top }}"

  private fun mark(text: String) = println("RM TEST $text")

  private fun relevant(trace: String, id: Long): String =
    trace.lines().map { it.removePrefix("D: ") }.filter { line ->
      line.startsWith("RM TEST") || line.startsWith("RM gesture") || line.startsWith("RM click") || line.startsWith("RM readMore") ||
        line.startsWith("RM selection") || line.startsWith("RM hover") || line.startsWith("RM node") || line.startsWith("RM follow") ||
        line.startsWith("RM keep") || line.startsWith("RM row item=$id ") || line.startsWith("RM item=$id ") || line.startsWith("RM text")
    }.takeLast(200).joinToString("\n")

  private val placed = SemanticsMatcher("is placed") { it.layoutInfo.isPlaced }

  private fun recordedEvents(): List<API> = json.decodeFromString(fixtureText("updates/group-read-more"))

  private fun chatInfo(event: API): ChatInfo = (event.result as CR.NewChatItems).chatItems.single().chatInfo
}

@Composable
private fun ChatOf(chat: State<Chat?>, markItemsRead: (List<Long>) -> Unit) = BubblePreview {
  SimpleXTheme {
    ChatLayout(
      chatsCtx = ChatModel.chatsContext,
      remoteHostId = remember { mutableStateOf(null) },
      chat = chat,
      unreadCount = remember { mutableStateOf(0) },
      composeState = remember { mutableStateOf(ComposeState(useLinkPreviews = true)) },
      composeView = { _ -> },
      scrollToItemId = remember { mutableStateOf(null) },
      attachmentOption = remember { mutableStateOf<AttachmentOption?>(null) },
      attachmentBottomSheetState = rememberModalBottomSheetState(initialValue = ModalBottomSheetValue.Hidden),
      searchValue = remember { mutableStateOf("") },
      useLinkPreviews = true,
      linkMode = SimplexLinkMode.DESCRIPTION,
      selectedChatItems = remember { mutableStateOf(null) },
      back = {},
      info = {},
      showReports = {},
      showSupportChats = {},
      showMemberInfo = { _, _ -> },
      loadMessages = { _, _, _ -> },
      deleteMessage = { _, _ -> },
      deleteMessages = {},
      archiveReports = { _, _ -> },
      receiveFile = { _ -> },
      cancelFile = {},
      joinGroup = { _, _ -> },
      startCall = {},
      endCall = {},
      acceptCall = { _ -> },
      acceptFeature = { _, _, _ -> },
      openDirectChat = { _ -> },
      forwardItem = { _, _ -> },
      updateContactStats = { },
      updateMemberStats = { _, _ -> },
      syncContactConnection = { },
      syncMemberConnection = { _, _ -> },
      findModelChat = { null },
      findModelMember = { null },
      setReaction = { _, _, _, _ -> },
      showItemDetails = { _, _ -> },
      addMembers = { _ -> },
      openGroupLink = {},
      markItemsRead = markItemsRead,
      markChatRead = {},
      changeNtfsState = { _ -> },
      onSearchValueChanged = {},
      closeSearch = {},
      onComposed = {},
      developerTools = false,
      showViaProxy = false,
      showSearch = remember { mutableStateOf(false) },
      showCommandsMenu = remember { mutableStateOf(false) },
      contentFilter = remember { mutableStateOf(null) },
      availableContent = remember { mutableStateOf(ContentFilter.initialList) },
      searchPlaceholder = null
    )
  }
}
