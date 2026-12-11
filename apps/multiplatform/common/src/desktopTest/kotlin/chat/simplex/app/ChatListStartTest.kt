package chat.simplex.app

import chat.simplex.common.model.*
import chat.simplex.common.platform.chatSendCmdRetry
import chat.simplex.common.views.chatlist.afterChatStart
import kotlinx.coroutines.*
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlin.test.*

class ChatListStartTest {
  private val sendCmd = chatSendCmdRetry

  @BeforeTest
  fun setUp() {
    ChatModel.currentUser.value = User.sampleData
  }

  @AfterTest
  fun tearDown() {
    ChatModel.chatsContext.chats.value.clear()
    ChatModel.userTags.value = emptyList()
    ChatModel.presetTags.clear()
    ChatModel.unreadTags.clear()
    ChatModel.priorityTags.clear()
    ChatModel.chatItemTTL.value = ChatItemTTL.None
    ChatModel.chatStarting.value = null
    ChatModel.currentUser.value = null
    BadgeModel.userId.value = null
    BadgeModel.badgeState.value = null
    chatSendCmdRetry = sendCmd
  }

  @Test
  fun firstChatsAreListedBeforeTheFullList() = runBlocking {
    val responses = Json.parseToJsonElement(fixtureText("priority/chats-silent")).jsonObject.getValue("commands").jsonObject
    var listedBeforeFullList: List<String>? = null
    var startingBeforeFullList = false
    chatSendCmdRetry = { _, cmd, _ ->
      if (cmd == "/_get chats 1 pcc=on") {
        listedBeforeFullList = ChatModel.chatsContext.chats.value.map { it.id }
        startingBeforeFullList = ChatModel.chatStarting.value != null
      }
      responses.getValue(cmd).toString()
    }
    ChatController.getUserChatData(null, firstChats = 1)
    assertEquals(listOf("#1"), listedBeforeFullList)
    assertTrue(startingBeforeFullList)
    assertEquals(listOf("#1", "@2"), ChatModel.chatsContext.chats.value.map { it.id })
  }

  @Test
  fun rowActionWaitsForTheStart() = runBlocking {
    val starting = CompletableDeferred<Unit>()
    ChatModel.chatStarting.value = starting
    val acted = CompletableDeferred<Unit>()
    withContext(Dispatchers.Main) { afterChatStart { acted.complete(Unit) } }
    withContext(Dispatchers.Main) {}
    assertFalse(acted.isCompleted)
    starting.complete(Unit)
    withTimeout(5_000) { acted.await() }
  }

  @Test
  fun rowActionRunsAtOnceWithoutStart() {
    var acted = false
    afterChatStart { acted = true }
    assertTrue(acted)
  }
}
