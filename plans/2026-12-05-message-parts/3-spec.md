# Long messages: specification

Part 3 of the plan, for the agents who implement and review it. Part 1: [1-people.md](1-people.md); decisions: [2-decisions.md](2-decisions.md); open questions: [questions.md](questions.md).

Paths: core `src/Simplex/Chat/` (`src/Simplex/Chat.hs` is named in full), Kotlin `apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/`, iOS `apps/ios/`, plugin `packages/simplex-chat-mcp/src/`. Lines are of master 8bfa78ff9, merged into this branch. This part includes the specification of the Read more plan (`plans/2026-12-07-read-more/3-spec.md` on `ep/read-more`), changed by D37: the core folds, and the apps draw what it sends (sections 1.7, 2.6, 3.4, 4.8).

## 1. Types

Types and signatures are confirmed by the owner before any body is written (sections 1 and 2).

### 1.1. Protocol, `Types.hs` and `Protocol.hs`

```haskell
-- Types.hs, beside SharedMsgId (:254), with the same instances (:256-270)
newtype PartsId = PartsId ByteString        -- 12 random bytes, drgRandomBytes (Library/Internal.hs:3598)

-- Protocol.hs
-- 24 - long texts in parts, edits as splices
msgPartsVersion :: VersionChat
msgPartsVersion = VersionChat 24            -- currentChatVersion (:99) becomes 24

maxMsgParts :: Int
maxMsgParts = 8

newtype TextVersion = TextVersion Int       -- 0 for a new text

-- The version of a text that has had more than one part, and the parts of this sending when the text needs more than one message.
data MsgParts = MsgParts {version :: TextVersion, split :: Maybe TextSplit}

data TextSplit = TextSplit
  { partsId :: PartsId,                     -- one per sending of a version in parts
    count :: Int,                           -- 2 .. maxMsgParts
    olderAppsLength :: Int                  -- characters at the end of content.text that new cores remove
  }

data MsgContainer = MsgContainer {..., parts :: Maybe MsgParts}          -- :759, last field; absent: one message without a version
XMsgUpdate :: {..., parts :: Maybe MsgParts} -> ChatMsgEvent 'Json       -- :487, last field

-- x.msg.part: part `part` of the sending partsId, sent after its head.
XMsgPart ::
  { partsId :: PartsId,
    part :: Int,
    text :: Maybe Text                      -- Nothing: lost at the relay or admin that sends it in history
  } ->
  ChatMsgEvent 'Json

-- x.msg.edit: version `version` of the text of item msgId, made by the splices from version - 1.
XMsgEdit ::
  { msgId :: SharedMsgId,
    version :: TextVersion,
    splices :: [Splice],
    mentions :: Map MemberName MsgMention,  -- of the resulting text
    ttl :: Maybe Int,
    live :: Maybe Bool,
    scope :: Maybe MsgScope,
    asGroup :: Maybe Bool,
    priority :: MsgPriority,
    asNew :: Maybe Bool
  } ->
  ChatMsgEvent 'Json

-- Positions and lengths in characters; applied in order, each to the text the previous one made.
data Splice = Splice {at :: Int, remove :: Int, insert :: Text}

XMsgPart_ :: CMEventTag 'Json               -- "x.msg.part"
XMsgEdit_ :: CMEventTag 'Json               -- "x.msg.edit"
```

The item's ID is not in `x.msg.part`: a part is found by its sender and its `partsId`, which the sender generates before any message is created, so the head and its parts are made in one step (`newTextEvents`, section 2.3). Two sendings of one text, by the author and by a relay in history, are never joined, and a member who states another member's `partsId` in a head of its own does not take that member's parts (section 2.2).

Parsing states the bounds, so that the handlers check nothing that the type states:

```
TextVersion   >= 0
MsgParts      split present, or version >= 1; version 0 without a split is the absent field, and is rejected
TextSplit     2 <= count <= maxMsgParts
              olderAppsLength >= 0; absent: 0
XMsgPart      2 <= part <= maxMsgParts
Splice        at >= 0
              remove >= 0
```

Properties of the new events:

```
hasNotification       XMsgPart_ False, XMsgEdit_ False (:1408, default case)
hasDeliveryReceipt    False for both (:1434, default case)
isForwardedGroupMsg   True for both (:552)
signableContent       True for both (:1459): the head, each part and each edit are signed on their own (D49)
requiresSignature     False for both (default case)
```

### 1.2. A long text, `Messages/Parts.hs`

The module declares the state with an export list that hides the constructors of `MsgPartsState` and `ReceivedSplit`, so only its functions change them. The state is stored with its item as JSON in `chat_items.msg_parts`.

```haskell
data MsgPartsState = MsgPartsState
  { version :: TextVersion,                 -- of the current text
    split :: Maybe ReceivedSplit,           -- the parts of the text last received whole; Nothing: it came in one message
    editSkipped :: Bool                     -- an edit of a later version was not applied
  }

data ReceivedSplit = ReceivedSplit
  { partsVersion :: TextVersion,            -- below version after an edit by splices
    partsId :: PartsId,
    count :: Int,
    parts :: NonEmpty TextPart              -- parts 1 .. k in order
  }

-- A part of the text, in order.
data TextPart
  = TPReceived {chars :: Int}               -- the text of a part, as received, a span of the item text in characters
  | TPSkipped                               -- a lost part: no text, its place is the end of the spans before it

-- A text and its state: the unit of the functions of section 2.1.
data LongText = LongText {text :: Text, state :: MsgPartsState}

data EditOutcome
  = EOApplied LongText                      -- the next version, applied
  | EOSkipped LongText                      -- a later version, a text that is not complete, or splices that do not apply
  | EOIgnored                               -- an older version, or the current version

-- The messages of a long item in history: the head's split, part 1, and parts 2 .. k with their numbers; Nothing: lost.
data HistoryParts = HistoryParts {split :: TextSplit, part1 :: Text, parts :: [(Int, Maybe Text)]}

-- The route of a message, against the head of the item it concerns (section 3.2).
data MsgRoute = SameRoute | OtherRoute
```

The invariants, kept by the functions of section 2.1:

```
1 <= length parts <= count <= maxMsgParts; 2 <= count
the first part is TPReceived; every TPReceived has chars > 0
partsVersion <= version
partsVersion < version  =>  length parts == count and no TPSkipped      -- edits apply only to complete texts
partsVersion == version  =>  text == the concatenation of the received spans
parts on their way:  partsVersion == version and length parts < count
lost parts:          some TPSkipped
complete:            split == Nothing, or length parts == count and no TPSkipped
```

`MCText`, `MCLink` and the other content kinds hold the whole received text in `text`, without the text for older apps (part 1, section 8). The text has no sign of a lost part (D39).

### 1.3. Items and sent messages, `Messages.hs` and `Library/Internal.hs`

```haskell
-- Messages.hs: the view of the state in the API, a new field of CIMeta (:525)
data CIMeta c d = CIMeta {..., msgParts :: Maybe CIMsgParts}

data CIMsgParts = CIMsgParts
  { count :: Int,                           -- 1 when the last text received whole came in one message
    received :: Int,
    skipped :: [SkippedPart],
    editSkipped :: Bool
  }

data SkippedPart = SkippedPart
  { part :: Int,
    at :: Int                               -- its place: a position in the whole item text, in characters
  }

-- Messages.hs:1225
data SndMessage = SndMessage {..., msgEventTag :: ACMEventTag}           -- a batch of x.msg.part only is sent without notification

-- Library/Internal.hs:3056
data NewSndChatItemData c = NewSndChatItemData {..., partMsgIds :: [MessageId], msgPartsState :: Maybe MsgPartsState}
```

`CIMeta.msgVerified` keeps its meaning, the signature of the message stored with the item; for a long item it is the head's, and every part placed on a verified head is verified (section 4.6), so it applies to the received text (D49). `SkippedPart.at` places "[part 3 skipped]" in the terminal app (D38); copies get the received text (D47); the apps show the warning icon when `skipped` is not empty (D39).

The fold of D37, a new field of `CIMeta` and of `ChatItemVersion` (`Messages.hs:1419`):

```haskell
data CIMeta c d = CIMeta {..., textFolded :: Maybe TextFold}             -- Just: the text fields contain the shown part
data ChatItemVersion = ChatItemVersion {..., textFolded :: Maybe TextFold}

-- what the apps need to know of the whole text of a folded item
data TextFold = TextFold
  { chainAddress :: Bool                    -- the whole text contains a payment address (hasChainAddress, Markdown.hs:333)
  }
```

`textFolded` is set only by the fold at the API boundary (section 1.7); it is `Nothing` everywhere in the core, so that it is absent from the JSON of every item that is not folded. `chainAddress` lets the app show the signing notice of a forward from the whole text (section 4.8), as a payment address can be below the fold.

### 1.4. Controller, `Controller.hs`

```haskell
data ChatController = ChatController {..., sendMsgParts :: TVar Bool, foldSettings :: TVar (Maybe FoldSettings)}
                                                                         -- beside encryptLocalFiles (:352); False, Nothing

data ChatCommand
  = ...
  | APISetSendMsgParts Bool                                              -- "/_send_parts on|off"
  | APISetFoldSettings FoldSettings                                      -- "/_fold <maxLines> <shownLines> <lineChars> <silentMaxLines> <silentShownLines>"
  | APIGetChatItem {chatRef :: ChatRef, chatItemId :: ChatItemId}        -- "/_get item <chatRef> <itemId>"
  | APIGetChatItemVersion {chatRef :: ChatRef, chatItemId :: ChatItemId, chatItemVersionId :: Int64}
                                                                         -- "/_get item version <chatRef> <itemId> <versionId>"
  | APISendMessages {..., splitMessages :: Bool}                         -- " split=on" after " sign=on" (D50, 3.3)
  | APIForwardChatItems {..., splitMessages :: Bool}                     -- " split=on" after the TTL (D50)

data ChatResponse
  = ...
  | CRChatItem {user :: User, chatItem :: AChatItem}                     -- whole: not folded
  | CRChatItemVersion {user :: User, chatItemVersion :: ChatItemVersion} -- whole: not folded

-- the fold of the items in a response or an event, for the app that set the numbers (section 1.7)
foldChatResponse :: FoldSettings -> ChatResponse -> ChatResponse
foldChatEvent :: FoldSettings -> ChatEvent -> ChatEvent

data ForwardConfirmation                                                 -- :1285
  = ...
  | FCPartsOnWay {itemsCount :: Int}
  | FCPartsSkipped {itemsCount :: Int}

data ChatErrorType
  = ...
  | CEMsgPartsRelays {relays :: [ContactName]}                           -- channel relays below msgPartsVersion
  | CEMsgPartsContact {messages :: Int}                                  -- the messages for a contact below msgPartsVersion (D50, 3.3)
```

### 1.5. Sending, `Library/Internal.hs`

```haskell
data PartsSending = PartsSending
  { partsOn :: Bool,                        -- sendMsgParts; True for history
    signed :: Bool,                         -- the head, its parts and the edit are signed
    pqSupport :: PQSupport                  -- PQSupportOn when a connection of the call has it: compressed parts are measured
  }

-- The fields of x.msg.update and x.msg.edit, as APIUpdateChatItem sets them now (Library/Commands.hs:839, :875).
data MsgEditFields = MsgEditFields
  { msgId :: SharedMsgId,
    content :: MsgContent,                  -- with the whole new text
    mentions :: Map MemberName MsgMention,
    ttl :: Maybe Int,
    live :: Maybe Bool,
    scope :: Maybe MsgScope,
    asGroup :: Maybe Bool,
    priority :: MsgPriority,
    asNew :: Maybe Bool
  }
```

`signed` is the Bool that the caller passes as `sign` to the group send function: for `x.msg.new`, `x.msg.update`, `x.msg.part` and `x.msg.edit`, `groupMsgSigning sign` (`Library/Internal.hs:2417-2428`) signs exactly when it is True, as `requiresSignature` is False for them and `badgePresented` concerns profile events only. It is `signMsgs` (`Library/Commands.hs:5140`) for a new item, `reuseSign || hasChainAddress` (`:876-878`) for an edit, and False in direct chats and in history.

### 1.6. Apps

```kotlin
// Kotlin, model/ChatModel.kt
data class CIMeta(..., val msgParts: CIMsgParts? = null, val textFolded: TextFold? = null) {   // :4201
  val partsOnWay: Boolean get() = msgParts?.let { it.received + it.skipped.size < it.count } == true
  val partsLost: Boolean get() = msgParts?.skipped?.isNotEmpty() == true
  val isFolded: Boolean get() = textFolded != null
}
@Serializable data class TextFold(val chainAddress: Boolean)
@Serializable data class CIMsgParts(val count: Int, val received: Int, val skipped: List<SkippedPart>, val editSkipped: Boolean)
@Serializable data class SkippedPart(val part: Int, val at: Int)
data class ChatItemVersion(..., val textFolded: TextFold? = null)                              // :6176
@Serializable @SerialName("partsOnWay") data class PartsOnWay(val itemsCount: Int) : ForwardConfirmation()       // :2780
@Serializable @SerialName("partsSkipped") data class PartsSkipped(val itemsCount: Int) : ForwardConfirmation()
@Serializable @SerialName("msgPartsRelays") class MsgPartsRelays(val relays: List<String>): ChatErrorType()
@Serializable @SerialName("msgPartsContact") class MsgPartsContact(val messages: Int): ChatErrorType()   // D50
// the item with the text of its whole copy: content, meta.itemText, formattedText, markdownBlocks; textFolded cleared
fun ChatItem.withWholeText(whole: ChatItem): ChatItem
```

```swift
// iOS, SimpleXChat/ChatTypes.swift, SimpleXChat/APITypes.swift and Shared/Model/AppAPITypes.swift
public struct CIMeta { ...; public var msgParts: CIMsgParts?; public var textFolded: TextFold?
                       public var partsOnWay: Bool; public var partsLost: Bool; public var isFolded: Bool }   // :4541
public struct TextFold: Decodable, Hashable { public var chainAddress: Bool }
public struct CIMsgParts: Decodable, Hashable { public var count: Int; public var received: Int; public var skipped: [SkippedPart]; public var editSkipped: Bool }
public struct SkippedPart: Decodable, Hashable { public var part: Int; public var at: Int }
public struct ChatItemVersion { ...; public var textFolded: TextFold? }    // :6861
enum ForwardConfirmation { ...; case partsOnWay(itemsCount: Int); case partsSkipped(itemsCount: Int) }   // AppAPITypes.swift:1683
public enum ChatErrorType { ...; case msgPartsRelays(relays: [String]); case msgPartsContact(messages: Int) }   // the second: D50
extension ChatItem { public func withWholeText(_ whole: ChatItem) -> ChatItem }
```

The types and functions of Read more in both apps, from the Read more plan, without its fold: the core folds (section 1.7).

Kotlin, `views/chat/item/TextItemView.kt` and `views/chat/item/FramedItemView.kt`:

```kotlin
// the formatted text that the item view draws
class ShownText(val formattedText: List<FormattedText>, val markdownBlocks: List<MarkdownBlock>?)

// FramedItemView.kt: the text that the item view draws, the live text of a live message (:503)
fun itemText(ci: ChatItem): String
// FramedItemView.kt: the formatted text of the item, the plain text as one segment, without the link of a chat card
fun itemShownText(ci: ChatItem): ShownText

// the text with "Read more" on a line of its own
fun withReadMore(text: ShownText, readMore: String): ShownText

// the item as the full-screen view draws it
sealed class FullMessage {
  class Text(val item: ChatItem): FullMessage()
  class MarkedDeleted(val item: ChatItem): FullMessage()
  object Closed: FullMessage()
}
fun fullMessage(items: List<ChatItem>, opened: ChatItem): FullMessage
fun showFullMessage(chatsCtx: ChatModel.ChatsContext, chat: Chat, ci: ChatItem)
```

Kotlin, changed signatures:

```kotlin
// model/ChatModel.kt, Format.Modal companion
const val Message = "message"

// views/chat/TextSelection.kt
data class ItemContext(
  val selectionIndex: Int = -1,
  val readMore: (() -> Unit)? = null,     // null: the item is not folded, or is drawn whole after "Read more"
  val whole: ChatItem? = null             // the whole copy of an extended item
)
fun getSelectedCopiedText(items: List<MergedItem>, revealedItems: Set<Long>, wholeItems: Map<Long, ChatItem>, linkMode: SimplexLinkMode): String
fun BoxScope.SelectionHandler(manager: SelectionManager, listState: State<LazyListState>, mergedItems: State<MergedItems>, revealedItems: State<Set<Long>>, wholeItems: State<Map<Long, ChatItem>>, linkMode: SimplexLinkMode): Modifier

// views/chat/item/TextItemView.kt: one parameter, with a default
fun MarkdownText(..., onReadMore: (() -> Unit)? = null)

// views/chat/item/FramedItemView.kt: one parameter, without a default: the folded text with "Read more", or null
fun CIMarkdownText(..., foldedText: ShownText?)

// views/chat/ChatView.kt
internal fun LazyListState.keepTopOfRow(items: MergedItems, id: Long)

// views/helpers/ModalView.kt
enum class ModalViewId { ..., FULL_MESSAGE }

// model/SimpleXAPI.kt
suspend fun apiSetFoldSettings(maxLines: Int, shownLines: Int, lineChars: Int, silentMaxLines: Int, silentShownLines: Int)
// D50: split added last to CC.ApiSendMessages and CC.ApiForwardChatItems, and the result of the two functions
sealed class SendResult<out T> {
  class Sent<T>(val items: List<T>): SendResult<T>()
  object Cancelled: SendResult<Nothing>()
  object Failed: SendResult<Nothing>()
}
suspend fun apiSendMessages(..., split: Boolean = false): SendResult<AChatItem>
suspend fun apiForwardChatItems(..., split: Boolean = false): SendResult<ChatItem>
// views/chat/ComposeView.kt: the compose view's send (:628), for the voice recording after Cancel (4.9)
suspend fun send(...): SendResult<ChatItem>
suspend fun apiGetChatItem(rh: Long?, type: ChatType, id: Long, scope: GroupChatScope?, itemId: Long): ChatItem?
suspend fun apiGetChatItemVersion(rh: Long?, type: ChatType, id: Long, scope: GroupChatScope?, itemId: Long, versionId: Long): ChatItemVersion?
```

iOS:

```swift
// SimpleXChat/ChatTypes.swift
public struct ShownText {
    public var formattedText: [FormattedText]
    public var markdownBlocks: [MarkdownBlock]?
    public init(formattedText: [FormattedText], markdownBlocks: [MarkdownBlock]?)
}
public func withReadMore(_ text: ShownText, _ readMore: String) -> ShownText
// Format
public static let modalMessage = "message"

// Shared/Views/Chat/ChatItemView.swift, EnvironmentValues
var readMore: (() -> Void)?      // default nil: the item is not folded, or is drawn whole after "Read more"
var wholeItem: ChatItem?         // default nil: the whole copy of an extended item

// Shared/Views/Chat/ChatItem/MsgContentView.swift, MsgContentView
var openModal: ((Format) -> Void)? = nil
enum FullMessage { case text(ChatItem), markedDeleted(ChatItem), closed }
func fullMessage(_ items: [ChatItem], _ opened: ChatItem) -> FullMessage
struct FullMessageView: View { @ObservedObject var chat: Chat; @ObservedObject var im: ItemsModel; let chatItem: ChatItem; let close: () -> Void }

// Shared/Views/Chat/ChatItem/FramedItemView.swift
func itemText(_ ci: ChatItem) -> String
func itemShownText(_ ci: ChatItem) -> ShownText

// Shared/Views/Chat/ChatItem/CIMetaView.swift: the warning icon is drawn when meta.partsLost, its signature unchanged
// Shared/Views/Chat/ChatItem/FramedItemView.swift
enum ItemIcon { case expand, lostPart }                          // the icons of an item with a tap of their own
struct ItemIconBounds: PreferenceKey {
    static var defaultValue: [ItemIcon: Anchor<CGRect>] = [:]
    static func reduce(value: inout [ItemIcon: Anchor<CGRect>], nextValue: () -> [ItemIcon: Anchor<CGRect>])
}

// Shared/Views/Chat/ChatView.swift
@State var extendedItems: Set<Int64>                       // ChatView
@State var wholeItems: [Int64: ChatItem]                   // ChatView
func updateItemsKeepingTop(of id: Int64, _ scrollView: EndlessScrollView<MergedItem>, _ items: [MergedItem])

// Shared/Model/SimpleXAPI.swift
func apiSetFoldSettings(maxLines: Int, shownLines: Int, lineChars: Int, silentMaxLines: Int, silentShownLines: Int) throws
// D50: split: Bool added last to ChatCommand.apiSendMessages and .apiForwardChatItems (AppAPITypes.swift:49, :65),
// and the result of the two functions, whose callers are ComposeView.swift:1792, :1819 and CommandsMenuView.swift:167
enum SendResult { case sent([ChatItem]), cancelled, failed }
func apiSendMessages(...) async -> SendResult
func apiForwardChatItems(...) async -> SendResult
func apiGetChatItem(type: ChatType, id: Int64, scope: GroupChatScope?, itemId: Int64) async throws -> ChatItem
func apiGetChatItemVersion(type: ChatType, id: Int64, scope: GroupChatScope?, itemId: Int64, versionId: Int64) async throws -> ChatItemVersion
```

### 1.7. The fold, `Markdown.hs` and `Messages.hs`

```haskell
-- Markdown.hs: the numbers of one fold
data FoldLimits = FoldLimits
  { maxLines :: Int,                        -- a text of more lines is folded: 24
    shownLines :: Int,                      -- to this many: 16
    lineChars :: Int                        -- characters in a line of a message: 32 on phones, 80 on desktop
  }

-- Messages.hs: the numbers that the app sets (D46, D51); the core folds only when they are set
data FoldSettings = FoldSettings
  { normal :: FoldLimits,                   -- 24, 16
    silent :: FoldLimits                    -- an item with priority MPSilent: 8, 4
  }
```

`/_fold` parses `1 <= shownLines < maxLines` for both pairs and `lineChars >= 1`, gives both limits that `lineChars`, and refuses other numbers. The app sends the same numbers for every chat and every layout (D46), so the core folds every item with them, without the layout of its chat. The numbers are the app's: they change with an app release, without a change of the core (P8).

An item is silent by `CIMeta.priority` (`Messages.hs:538`): the received item keeps the priority its sender set in `x.msg.new` or `x.msg.update` (`cmPriority`, `Library/Internal.hs:3123`), as `allowedPriority` changes only `MPHigh` (`Protocol.hs:694-697`), and the sender's item keeps its own. So no field or protocol change is needed; an update that changes the priority changes the item's fold.

The plugin's silent messages, at master e76b323e2: agents' messages (`hub.ts:577`), steps and notes, small lines of a few words, the plan of a prompt (`:811`), and each part of an answer posted as several messages except the last (`:1259`). So the plan and those answer parts also fold at the silent numbers, until the plugin sends a long answer as one message (R12).

## 2. Signatures

### 2.1. `Messages/Parts.hs`, new: pure functions with laws

```haskell
-- sending
splitText :: (Int -> Text -> Bool) -> Text -> Maybe (NonEmpty Text)
olderAppsText :: Text -> Text
textSplices :: Text -> Text -> [Splice]
applySplices :: [Splice] -> Text -> Maybe Text
sentText :: MsgParts -> NonEmpty Text -> LongText

-- receiving
newLongText :: MsgParts -> Text -> LongText
placePart :: PartsId -> Int -> Maybe Text -> LongText -> Maybe LongText
skipPartsOnWay :: LongText -> LongText
applyEdit :: MsgRoute -> TextVersion -> [Splice] -> LongText -> EditOutcome
msgRoute :: Maybe GroupMemberId -> Maybe GroupMemberId -> MsgRoute
replaceText :: MsgParts -> Text -> LongText -> Maybe LongText

-- views
partsOnWay :: MsgPartsState -> Maybe PartsId
msgPartsView :: MsgPartsState -> CIMsgParts
skippedPartSign :: Int -> Text               -- "[part 3 skipped]", for the terminal app (D38)
historyParts :: LongText -> Maybe HistoryParts
```

- `splitText fits t` returns the parts of `t`, at most `maxMsgParts`, each of which fits its message: `fits k p` is True when part `k` with text `p` fits (section 4.1).
- `olderAppsText part1` is the text appended to part 1: a newline, a line that closes the code block when `part1` ends inside one (D35), and the line `!- ... (long message, upgrade the app)!` (D32).
- `textSplices old new` compares the lines of the two texts, line breaks included: common first and last lines are skipped; the remaining lines are matched by their longest common subsequence when neither side has more than 1,000 of them, otherwise they form one splice. Each run of changed lines is one splice, with the common prefix and suffix of its characters trimmed.
- `sentText` is the sender's text and state after sending; `partsOnWay` is the `partsId` of parts on their way, the value of the column `msg_parts_id`.
- `placePart pid k Nothing` marks part `k` lost in its place, as a later part marks the parts before it: history sends a part lost at the relay this way.
- `applyEdit route`: `msgRoute` of the item's `forwardedByMember` and the message's (section 3.2); a direct chat has one route, `SameRoute`.
- `historyParts` is Nothing when the current text is not made of received parts: it came in one message or was edited by splices. Its parts are parts 2 .. k, the received ones with their text and the lost ones with Nothing; parts on their way are not in it.
- `msgPartsView` places each lost part at the sum of the `chars` of the received parts before it.

Laws, checked by property tests in `tests/MessagePartsTests.hs`:

```
splitText:          splitText fits t == Just ps  =>  T.concat ps == t
                    splitText fits t == Just ps  =>  and (zipWith fits [1 ..] ps) && length ps <= maxMsgParts
                    each part is whole characters: T.unpack (T.concat ps) == T.unpack t
textSplices:        applySplices (textSplices a b) a == Just b
                    textSplices a a == []
applySplices:       applySplices [] t == Just t
                    applySplices (s1 <> s2) t == (applySplices s1 t >>= applySplices s2)
placePart:          placing parts 2 .. n of a sending in order after newLongText gives the text and state of sentText
                    placePart of a part with another partsId, or with k < next, == Nothing
                    placePart pid k Nothing marks parts next .. k lost and adds no text
skipPartsOnWay:     idempotent; partsOnWay of the result == Nothing
historyParts:       placing the parts of historyParts lt after newLongText of its head gives lt with editSkipped False,
                    for every lt made of received parts: complete, with lost parts, or with parts on their way;
                    an edit that the relay missed is found by the new member from a later edit, as part 1 states for any
                    recipient (section 7)
msgPartsView:       for each lost part p at position a: the received parts before p are the first a characters of the text
olderAppsText:      parsing part1 <> olderAppsText part1 with the current parser ends outside a code block,
                    and its last segment has format Small
```

### 2.2. `Store/Messages.hs`

```haskell
-- new
getMsgPartsState :: DB.Connection -> ChatItemId -> IO (Maybe MsgPartsState)
getDirectCIIdByPartsId :: DB.Connection -> User -> Contact -> PartsId -> IO (Maybe ChatItemId)
getGroupCIIdByPartsId :: DB.Connection -> User -> GroupInfo -> Maybe GroupMember -> PartsId -> IO (Maybe ChatItemId)
getDirectCIIdsPartsOnWay :: DB.Connection -> User -> Contact -> IO [ChatItemId]
getGroupCIIdsPartsOnWay :: DB.Connection -> User -> GroupInfo -> GroupMember -> Maybe GroupChatScopeInfo -> IO [ChatItemId]
-- writes msg_parts, msg_parts_id and updated_at, and returns the item as the API shows it
setCIPartsState :: DB.Connection -> User -> ChatItem c d -> MsgPartsState -> UTCTime -> IO (ChatItem c d)
-- the signed messages of a long item after its head, for history (section 4.5): its parts and its edits by splices
addChatItemSignedMsg :: DB.Connection -> ChatItemId -> SignedMsg -> IO ()
getChatItemSignedMsgs :: DB.Connection -> ChatItemId -> IO [SignedMsg]

-- changed: a new head also deletes the item's rows of chat_item_signed_msgs
updateChatItemSignedMsg :: DB.Connection -> ChatItemId -> Maybe SignedMsg -> Maybe GroupMemberId -> IO ()   -- :2828
```

- `setCIPartsState` writes `msg_parts` and `msg_parts_id` (`partsOnWay`) in one statement, so that the two columns agree, and sets `updated_at` and `CIMeta.updatedAt` to the time given, so that the apps animate the dots for 10 seconds after each part (`meta.recent`, Kotlin `model/ChatModel.kt:4223`, iOS `SimpleXChat/ChatTypes.swift:4563`). It returns the item with `CIMeta.msgParts = msgPartsView`, so that `CEvtChatItemUpdated` and `CEvtNewChatItems` contain it.
- The item queries (`:2750`, `:3169`, `:3282`) read `msg_parts` in `ChatItemModeRow` (`:2314`); `toDirectChatItem` (`:2339`) and `toGroupChatItem` (`:2402`) build `CIMeta.msgParts`.
- `getGroupCIIdByPartsId` takes the part's sender, so that a member who states another member's `partsId` in a head of its own does not take that member's parts. It finds, among the items with parts on their way, the item with the `partsId` of the sender: for a member, the member's own item (`group_member_id`), and, when the member is an owner, also an item received as the channel (`group_member_id IS NULL`); for no member, a part forwarded as the channel, an item received as the channel. A part of a post made as the channel is forwarded as its head is: with its author when it is signed, as a signed message is, and as the channel when it is not (`Store/Delivery.hs:162`). The items of the channel are the posts of all owners, so a part of the channel is placed on the first item of the channel, by `chat_item_id`, with its `partsId`. Items marked deleted are not found (part 1, section 7).
- `getGroupCIIdsPartsOnWay` returns the author's items with parts on their way in one chat scope (`group_scope_tag`, `group_scope_group_member_id`): the author's own items, and the items received as the channel whose signed head the author signed (`item_signed_by_group_member_id`, written for items of the main scope, `Store/Messages.hs:626-631, 652-655`). A list, as one author can have one such item on each route (section 3.2). A post made as the channel without a signature has no known author, so D30 does not apply to it (R21).
- Item creation is unchanged: the state is written by `setCIPartsState` after the item is created, the only writer of `msg_parts`.
- `addChatItemSignedMsg` adds a row only for an item included in history, as `updateChatItemSignedMsg` writes only such items (`:2829-2832`); the rows are kept in the order added and deleted with the item.

### 2.3. `Library/Internal.hs`

```haskell
-- new: the messages of a new text, the head first: one message as now, or the head and its parts
newTextEvents :: PartsSending -> TextVersion -> MsgContainer -> CM (NonEmpty (ChatMsgEvent 'Json), Maybe MsgPartsState)

-- new: the messages of an edit of a sent item: x.msg.update as now, x.msg.edit, or the head of the whole text and its parts;
-- the Bool: the edit must carry the whole text
editTextEvents :: PartsSending -> Bool -> Maybe LongText -> MsgEditFields -> CM (NonEmpty (ChatMsgEvent 'Json), Maybe MsgPartsState)

-- new: the results of one call, grouped by item as the events were
groupByItem :: NonEmpty (NonEmpty a) -> [Either ChatError SndMessage] -> [NonEmpty (Either ChatError SndMessage)]

-- new: the notification flag of a batch
batchMsgFlags :: MsgFlags -> [SndMessage] -> MsgFlags

-- new: the mentions of the given names, the part of getRcvCIMentions (:338-344) after it reads the names of the text
rcvCIMentions :: DB.Connection -> User -> GroupInfo -> [ContactName] -> Map MemberName MsgMention -> IO (Map MemberName CIMention)

-- changed: the container, wrapped in XMsgNew by the callers (Library/Commands.hs:5198; sendHistory, :1558)
prepareGroupMsg :: ... -> ExceptT StoreError IO (MsgContainer, Maybe (CIQuote 'CTGroup))     -- :214

-- changed: several events with the caller's flags, a result for each; sendGroupMessage (:2672) takes its one result as now
sendGroupMessageFlags :: MsgEncodingI e => User -> GroupInfoKeys -> Maybe GroupChatScope -> [GroupMember] -> Bool -> MsgFlags -> NonEmpty (ChatMsgEvent e) -> CM (NonEmpty (Either ChatError SndMessage))   -- :2676

-- changed: a quoted text is cut to maxQuotedTextLength
quoteContent :: MsgContent -> MsgContent -> Maybe (CIFile d) -> MsgContent           -- :374
maxQuotedTextLength :: Int                                                           -- 1,000 characters
```

- `newTextEvents sending v mc`: when `XMsgNew mc` fits one message by today's check, `encodeChatMessage maxEncodedMsgLength` (`Store/Messages.hs:248-249`), without the room of `fits` for a signature, the result is that message, so that a text sent today is sent as today. That message has `parts = MsgParts {version = v, split = Nothing}` when `v > 0`, with the state of a versioned text, and no `parts` and no state for `v == 0`. Otherwise, with `partsOn` and at most `maxMsgParts` parts, the head and its parts with a new `PartsId`; otherwise `ChatErrorStore SELargeMsg` (part 1, R7).
- `editTextEvents sending whole lt_ fields`: parts are on when `partsOn` or `lt_` is present (R19). Without `lt_`, a text that fits one message by today's check is `XMsgUpdate` as now. With `lt_`, `textSplices (text lt) (text of fields)` is sent as `x.msg.edit` with the next version when its message passes `fits`, its inserted text is shorter than the new text, `whole` is False, and, when `signed`, the edits by splices since the last whole text are fewer than its parts (`version - partsVersion < count`); otherwise the whole text with the next version, as in `newTextEvents`. When `signed`, every message of the result is signed, the parts too (D49).
- `APIUpdateChatItem` passes `whole` True for a signed edit of an unsigned item (`reuseSign` False and `hasChainAddress`, `Library/Commands.hs:876-878`), so that recipients get a signed head and verify the text, as a signed `x.msg.update` makes an item signed today (`:883`, `Library/Subscriber.hs:2464`); and for the last update of a signed live message (`live` off, `itemLive` on). With the count of edits, this bounds the stored rows of a signed item (section 4.6) to its parts and as many edits.
- `groupByItem` takes one result for each event, in order; an item with fewer results than events gets the internal error that names this requirement, as the callers log a length mismatch now (`Library/Commands.hs:5082`).
- `batchMsgFlags flags msgs` is `flags` with `notification = False` when every message of the batch is `x.msg.part`. It is applied to each batch in `batchSendConnMessagesB` (`:2531`) and in `prepareMsgReqs` of `sendGroupSignedMessages_` (`:2856`), so that parts are sent without notification, also when they are sent as pending messages (`sendPendingGroupMessages`, `:2972-2977`).
- `sendGroupSignedMessages_` (`:2811`): for a member of `MSAForwarded`, the `x.msg.part` messages of the call are also stored as pending messages of that member, and not listed in `GroupSndResult.pending`, so that its status stays "forwarded" (section 4.3). Heads are not stored: a part creates no item, so a pending part never brings back an item that the member deleted or a moderator removed.
- `sendGroupMessageFlags` returns the result of each event. `APIUpdateChatItem` fails when the head of the edit fails, as an edit fails now; otherwise the item is updated, and the errors of parts are reported by `CEvtChatErrors`, as for a new item (section 4.1).

### 2.4. `Library/Subscriber.hs`

```haskell
-- new, beside messageFileDescription (:2021) and groupMessageFileDescription (:2030)
messagePart :: Contact -> PartsId -> Int -> Maybe Text -> RcvMessage -> CM ()
groupMessagePart :: GroupInfo -> Maybe GroupMember -> PartsId -> Int -> Maybe Text -> RcvMessage -> CM (Maybe DeliveryTaskContext)

-- new, beside messageUpdate (:2127) and groupMessageUpdate (:2373), with their parameters and version and splices for content
messageEdit :: Contact -> SharedMsgId -> TextVersion -> [Splice] -> RcvMessage -> MsgMeta -> Maybe Int -> Maybe Bool -> MsgPriority -> CM ()
groupMessageEdit :: GroupInfo -> Maybe GroupMember -> SharedMsgId -> TextVersion -> [Splice] -> Map MemberName MsgMention -> Maybe MsgScope -> RcvMessage -> UTCTime -> Maybe Int -> Maybe Bool -> Maybe Bool -> MsgPriority -> Maybe Bool -> CM (Maybe DeliveryTaskContext)

-- new: D30, before every event of the author other than x.msg.part; the item of an edit is excluded, as applyEdit marks it
skipDirectPartsOnWay :: Contact -> Maybe SharedMsgId -> CM ()
skipGroupPartsOnWay :: GroupInfo -> GroupMember -> Maybe GroupChatScopeInfo -> Maybe SharedMsgId -> RcvMessage -> CM ()
```

A part without text marks its part lost, in a direct chat as in a group: its sender is the author, a relay or an admin, each of whom can also leave the part out. A part with text for a verified head is checked as `requireVerifiedEdit` checks an edit (`Library/Subscriber.hs:2439-2446`): a verified part is placed; an unsigned one is not placed and creates today's bad-signature item; a signed one without a key to verify it is dropped with a log (D49).

`skipGroupPartsOnWay` takes a known author: it is called for the events that state their chat scope, `x.msg.new`, `x.msg.update`, `x.msg.edit`, `x.msg.del` and `x.msg.react`, when the author is known (R21).

### 2.5. `Library/Commands.hs`

Signatures are unchanged. `sendContactContentMessages` (`:5063`) and `sendGroupContentMessages_` (`:5134`) make each item's messages by `newTextEvents`, send the messages of all items in one call of `sendDirectContactMessages` or `sendGroupMessages`, and group the results by `groupByItem`. `APIUpdateChatItem` (`:824`) builds `MsgEditFields` where it builds `XMsgUpdate` now (`:839`, `:875`) and sends the events of `editTextEvents` in one call: `sendDirectContactMessages` for a contact, `sendGroupMessageFlags` with its flags for a group (`:877-878`). The update links the head's message with the item, as now, and each part's message by `insertChatItemMessage_` (`Store/Messages.hs:2639`), and writes the returned state by `setCIPartsState`.

The author's own signed messages are kept for history as a recipient's are (section 4.6), from `SndMessage.signedMsg_` (`Messages.hs:1225-1230`):

```
a new item                 the head by createNewChatItem_, as now (Store/Messages.hs:626-631); each part by addChatItemSignedMsg
an edit, x.msg.edit        addChatItemSignedMsg; not updateChatItemSignedMsg (:884), which would replace the head with the edit
an edit, the whole text    updateChatItemSignedMsg with the head, as now (:884), which deletes the rows; each part by addChatItemSignedMsg
an edit, one message       updateChatItemSignedMsg, as now
```

The commands of the fold, beside `APIGetChatItemInfo` (`:756-774`), whose `getAChatItem` (`Store/Messages.hs:3414`) and list of versions they use:

```
APISetFoldSettings s               -> chatWriteVar foldSettings (Just s) >> ok_, as APISetEncryptLocalFiles (:674)
APIGetChatItem chatRef itemId      -> CRChatItem user <$> getAChatItem chatRef itemId
APIGetChatItemVersion chatRef itemId versionId ->
  versions = getChatItemVersions itemId, or [mkItemVersion ci] when there are none, as APIGetChatItemInfo lists them (:757-759)
  the version with chatItemVersionId == versionId -> CRChatItemVersion user v; none -> a command error
```

`allowRemoteCommand` (`Controller.hs:750`) returns False for `APISetFoldSettings`, as for `APISetEncryptLocalFiles` (`:760`): the numbers are those of the app that the core serves, and a desktop that controls a phone folds the phone's responses with its own (section 4.8).

### 2.6. Apps, plugin and bot libraries

```kotlin
// Kotlin, views/chat/item/TextItemView.kt
private fun typingIndicator(recent: Boolean, typingIdx: Int, still: Boolean): AnnotatedString      // :108
```

```typescript
// plugin, messages.ts:195: live, or parts on their way
export function isLive({meta}: T.ChatItem): boolean
// simplex-chat-nodejs, src/bot.ts:111: unchanged signature; items with parts on their way are held
export function subscribeChatItems(bot, onMessage, commands): void
```

```python
# simplex-chat-python, src/simplex_chat/client.py:675: unchanged signature; items with parts on their way are held
async def _dispatch_event(self, event: CEvt.ChatEvent) -> None
```

### 2.7. The fold

```haskell
-- Markdown.hs, beside markdownText (:998): the shown part of a text, as its source text and its parse; Nothing: the text is within maxLines
foldMarkdown :: FoldLimits -> (FormattedText -> Text) -> Text -> ParsedMarkdown -> Maybe (Text, ParsedMarkdown)

-- Messages.hs
drawnText :: Map MemberName CIMention -> FormattedText -> Text                        -- the text the apps draw for a segment
itemFoldLimits :: FoldSettings -> CIMeta c d -> FoldLimits                             -- silent for priority MPSilent, otherwise normal
foldChatItem :: FoldLimits -> ChatItem c d -> ChatItem c d
foldItemVersion :: FoldLimits -> Map MemberName CIMention -> ChatItemVersion -> ChatItemVersion
foldAChatItem :: FoldSettings -> AChatItem -> AChatItem
foldAChat :: FoldSettings -> AChat -> AChat
foldAChatItemUpdate :: FoldSettings -> AChatItemUpdate -> AChatItemUpdate             -- both items: the updated one and the previous one
```

- Every item is folded with the numbers that the app set, whatever the layout of its chat (D46): `foldChatItem (itemFoldLimits s (meta ci)) ci`, and the versions of item info with the limits of their item (D51).
- `drawnText` is the core's copy of the apps' `segmentDisplayText` (Kotlin `views/chat/item/TextItemView.kt:117-140`), for counting lines: a mention as `@` and the member's alias or name; a hyperlink as its text; a SimpleX link without text as its English description and "(via host)", as in the description mode, the default of the apps, which only developer tools change (Kotlin `views/usersettings/DeveloperView.kt:71`, iOS `Shared/Views/UserSettings/DeveloperView.swift:73-82`); a chain address link as its text, or its amount or short address; an escape as nothing; a markup token as the apps draw it: a line break for a line or hard break, a space for a soft break, nothing for a mark. Other segments are their text.
- `foldChatItem` folds the text of an item with message content: `foldMarkdown` of the content's `text`, from which the item's formatted text is parsed (`Messages.hs:664-671`), with `drawnText` of the item's mentions; when it folds, it sets the content's `text`, `itemText` as `msgContentText` of the new content, `formattedText`, `markdownBlocks` and `textFolded = Just TextFold {chainAddress}`, where `chainAddress` is `hasChainAddress` (`Markdown.hs:333`) of the whole formatted text, as the core decides by it to sign a forward (`Library/Commands.hs:5140`). `foldItemVersion` sets the same fields of a version. Other items are unchanged.
- `foldChatResponse` and `foldChatEvent` fold every item of every response and event that contains items (`Controller.hs:830-1042`): `foldAChatItem` for each `AChatItem` (`CRChatItems`, `CRChatItemInfo` with its versions by `foldItemVersion` and its forwarded item, `CRNewChatItems`, `CRChatItemUpdated`, `CRChatItemNotChanged`, `CRFileTransferStatusXFTP`, the file responses, `CEvtNewChatItems`, `CEvtChatItemsStatusesUpdated`, `CEvtChatItemNotChanged` and the file events); `foldAChatItemUpdate` for `CEvtChatItemUpdated`, whose `AChatItemUpdate` holds the updated item and the previous one (`Messages.hs:490`, encoded as `chatItem` and `prevChatItem`, `:1620-1622`), so that a part or a live update does not send the whole previous text; both items of each `ChatItemDeletion` (`deletedChatItem`, `toChatItem`, `Controller.hs:1491-1494`) for `CRChatItemsDeleted` and `CEvtChatItemsDeleted`; the item of `CIReaction` (`chatItem :: CChatItem c`, `Messages.hs:681-686`) for `CRChatItemReaction` and `CEvtChatItemReaction`; and `foldAChat` for `CRApiChats`, `CRApiChat`, `CRNewPreparedChat` and `CEvtReceivedContactRequest`. The apps read only the meta of `prevChatItem` (Kotlin `model/SimpleXAPI.kt:3893-3913`, iOS `Shared/Model/SimpleXAPI.swift:3299`), which the fold does not change. `CRChatItem` and `CRChatItemVersion` are not folded, nor `CRChats`, the response of the terminal app's `/chats` (`Library/Commands.hs:3601-3606`), which the apps do not send.

Laws, checked by property tests in `tests/MarkdownTests.hs`, for every text `t`, its parse `pm` and limits `l`:

```
foldMarkdown:  Nothing  <=>  the lines of t, counted as section 4.8 states, are at most maxLines l,
                             and length t <= srcMax l
               Just (t', pm'):  the segments of pm' are segments of pm in order, the last of them possibly cut, and "…" when
                                the cut falls inside a line; the drawn text of pm' without "…" is a prefix of the drawn text of pm
               Just (t', _):    length t' <= srcShown l + 1
               Just (_, pm'):   the counted lines of pm' are at most shownLines l, and one more for "…", unless its first line
                                starts with a link that is longer and within srcShown l: then it is that line
               Just (_, pm'):   every block range of pm' lies within its segments
               for a plain text (formattedText Nothing):  Just (t', ParsedMarkdown Nothing Nothing), t' a prefix of t, with "…"
                                                          when the cut falls inside a line
foldChatItem:  isJust (textFolded (meta (foldChatItem l ci)))  <=>  foldMarkdown of ci's content text is Just
               chainAddress of it == hasChainAddress of ci's whole formatted text
```

The core folds once, where it hands responses and events to the app (section 4.8); the items it reads and stores stay whole.

## 3. State machines

### 3.1. A long text at the recipient

Schema, one item: `LongText` (section 1.2).

```mermaid
stateDiagram-v2
  [*] --> OnWay: head, count > 1
  [*] --> Complete: head, one message
  OnWay --> OnWay: part next
  OnWay --> Complete: part count
  OnWay --> Lost: part k > next
  OnWay --> Lost: message of the author, same route and scope
  Lost --> Lost: part k > next
  Complete --> Complete: edit v + 1
  Complete --> EditSkipped: edit > v + 1
  OnWay --> EditSkipped: edit; on the route of the head, the parts on their way are also lost
  Lost --> EditSkipped: edit
  EditSkipped --> EditSkipped: edit v + 1, applied when complete, or a later edit
  Lost --> OnWay: whole text, count > 1
  EditSkipped --> OnWay: whole text, count > 1
  Complete --> OnWay: whole text, count > 1
  OnWay --> Complete: whole text, one message
  Lost --> Complete: whole text, one message
  EditSkipped --> Complete: whole text, one message
```

Each state is read from the last row of `msg_parts`:

```
OnWay         partsOnWay /= Nothing, no TPSkipped
Lost          some TPSkipped
Complete      complete (section 1.2), not editSkipped
EditSkipped   editSkipped
```

Lost and parts on their way can hold together (part 3 lost, part 5 on its way): the dots and the warning icon are both shown (D29, D39). `EditSkipped` holds with a text that is complete at an earlier version: an edit of the next version is applied to it, and the mark stays, as a later version was already lost (part 1, Example 3).

Pseudocode of `Messages/Parts.hs`; `next = length parts + 1`:

```
newLongText MsgParts {version, split} t:
  split Nothing      -> LongText t (MsgPartsState version Nothing False)
  split (Just s)     -> LongText (T.dropEnd (olderAppsLength s) t)
                          (MsgPartsState version (Just (ReceivedSplit version (partsId s) (count s) [TPReceived (length of the text)])) False)

placePart pid k t_ lt:
  Nothing unless pid == partsId, partsVersion == version and next <= k <= count
  t_ Nothing  -> lostTo k lt                          -- lost at the relay that sends history
  t_ (Just t) ->
    lt' = lostTo (k - 1) lt
    text' = text lt' <> t; parts' = parts lt' ++ [TPReceived (length t)]

skipPartsOnWay lt = lostTo count lt          -- unchanged when no part is on its way

lostTo k lt: for each p in next .. k: parts += TPSkipped          -- the text is unchanged (D39)

applyEdit route v splices lt
  | v <= version = EOIgnored
  | otherwise = let lt' = case route of SameRoute -> skipPartsOnWay lt; OtherRoute -> lt in
      if v == version + 1 && complete lt'
        then case applySplices splices (text lt') of
          Just t' -> EOApplied lt' {text = t', version = v}
          Nothing -> EOSkipped lt' {editSkipped = True}
        else EOSkipped lt' {editSkipped = True}

replaceText ps t lt
  | version ps <= version (state lt) = Nothing
  | otherwise = Just (newLongText ps t)       -- clears lost parts and editSkipped
```

Edits are checked against the version before any part is marked lost (part 1, section 7): an older or the current version leaves the text as it is.

### 3.2. The route and scope of a message

```
msgRoute itemFwd msgFwd = if isJust itemFwd == isJust msgFwd then SameRoute else OtherRoute
D30 applies     = author known && message scope == item scope && msgRoute (forwardedByMember item) (forwardedByMember msg) == SameRoute
```

- `forwardedByMember` of the item is `CIMeta.forwardedByMember` (`Messages.hs:542`), of the message `RcvMessage.forwardedByMember` (`:1246`). In channels every message is forwarded by a relay, so every message is on the route of its head. In groups without relays, a message on the members' own connection after a head forwarded by an admin is on another route (part 1, section 6), and does not show the parts as lost (R21).
- The author is known when the message has a member: a post made as the channel without a signature has none (`fwdSender = FwdChannel`, `Store/Delivery.hs:162`; `Library/Subscriber.hs:4139`), so it marks no parts as lost.
- The scope is the chat scope the message states: relays and admins forward the main scope and support scopes by separate workers (`Delivery.hs:88-91`), so messages of two scopes are not in one order.

### 3.3. The sender

```mermaid
flowchart TD
  T["Text of a new item or of an edit"] --> C{"Item with a parts state?"}
  C -->|"yes"| S{"Splices fit one message, are shorter than the new text, and the whole text is not required (2.3)?"}
  S -->|"yes"| ED["x.msg.edit, version + 1"]
  S -->|"no"| W{"Fits one message, by today's check?"}
  W -->|"yes"| V1["x.msg.update with parts {version + 1}"]
  W -->|"no"| N2{"Up to 8 parts?"}
  N2 -->|"yes"| HW["x.msg.update with parts {version + 1, split}: the head and parts 2..n"]
  N2 -->|"no"| E["SELargeMsg, today's alert"]
  C -->|"no"| F{"Fits one message, by today's check?"}
  F -->|"yes"| ONE["x.msg.new or x.msg.update, as now"]
  F -->|"no"| ON{"Toggle on?"}
  ON -->|"no"| E
  ON -->|"yes"| N{"Up to 8 parts?"}
  N -->|"no"| E
  N -->|"yes"| K{"To a contact whose app is older?"}
  K -->|"no"| H["the head and parts 2..n: version 0 for a new item, 1 for an edit"]
  K -->|"yes, a new item, not live"| SP{"split=on?"}
  SP -->|"no"| CT["CEMsgPartsContact {messages}: the app asks (D50)"]
  SP -->|"yes"| SPL["several items, one ordinary message each (D48)"]
  K -->|"yes, an edit or a live message"| E
```

An item without a parts state is at version 0, so its first edit with parts states version 1. In a channel, a new item with parts and an edit by `x.msg.edit` or with parts are refused with `CEMsgPartsRelays` while a relay is below `msgPartsVersion` (R9).

A contact whose app is older (D48) is one where no connection of the contact has `msgPartsVersion` in its peer's range, as the link notice checks a contact's version (`Library/Commands.hs:1426`). In `sendContactContentMessages` (`:5063`), which sends new and forwarded items to a contact, the text of such an item, when it needs 2 to 8 parts, is sent as several items, one `x.msg.new` each, without parts or versions: `splitText` cuts it, with `fits k p` true when `x.msg.new` of item `k` with text `p` fits one message; the first item has the quote, the attachment and the forward reference of the composed message, the later items only their text, and each has the item's TTL. `CRNewChatItems` lists the items in order, as they are saved and sent in one call.

The split is decided, and the text cut, before any file work, so that a refusal leaves no upload and no copy. In `sendContactContentMessages` it comes before `setupSndFileTransfers` (`:5077`): the first item is measured with the invitation that `xftpSndFileTransfer_` sends, `xftpFileInvitation fileName fileSize dummyFileDescr` with its badge proof (`Library/Internal.hs:448-450`), which is made there from `checkSndFile` (`:4177-4185`) and `directChatBinding` (`Internal.hs:2438-2441`), neither of which writes, and passed to the file setup. A forward names each copy in `prepareForward` (`generateNewFileName` and `uniqueCombine`, `:1228-1229`), and creates and copies it (`:1230-1236`) after the decision.

Refused with `SELargeMsg`, today's alert, to such a contact: a live message that needs more than one message, at its start or by an update, as its updates are edits and a split start would make several live items, which `assertMultiSendable` prohibits (`:5234-5243`); and an edit to a text over one message, by `APIUpdateChatItem`. The message sent with a connection request (`APIConnectPreparedContact`, `:2366-2370`) stays one message, as now, as the contact's version is not known before the connection.

The alert before sending (D50): without `split=on`, `APISendMessages` and `APIForwardChatItems` are refused with `CEMsgPartsContact {messages}`, the number of items they would send, at the decision above; the app shows the alert, and Send repeats the command with `split=on` (section 4.9). The terminal app's own sends (`:2648-2741`, `:2786`, `:3597`, `:3639`, `:3648`) pass `split=on`, as it shows no alert; `View.hs` shows the refusal of `/_send` as "<n> messages for a contact with an older app: send with split=on".

### 3.4. The fold in the apps

The core folds; the apps draw what it sends and keep the whole text of the messages a person extends. Per open chat:

```
extended: Set<ItemId>              -- saved across a rotation of the screen; empty when another chat is opened
whole: Map<ItemId, ChatItem>       -- the whole copies of extended items; not saved, as each is up to 120 KB
-- ci: the item in the chat's items, as the core sent it; folded when long, also while it is extended
drawn(ci)    = ci.meta.isFolded && whole[ci.id] != null ? ci.withWholeText(whole[ci.id]) : ci
readMore(ci) = ci.meta.isFolded && whole[ci.id] == null ? action : null      -- the fold and "Read more" are drawn when not null
expandIcon(ci) = ci.meta.isFolded                    -- at the top right of the text (D52)

on Read more:  w = apiGetChatItem(ci); then on the main thread: keep the top of ci's row; extended += ci.id; whole[ci.id] = w
on each new value of ci, and on its first drawing, while ci.id in extended and ci.meta.isFolded:
               whole[ci.id] = apiGetChatItem(ci)            -- a part, an edit or a live update below the fold
```

An extended item is loaded again on each new value, also when only its reactions or status changed. A narrower condition misses edits: an edit below the fold of an item already edited changes none of the fields the app has (`updatedChatItem` keeps `itemEdited` true and `updatedAt` as it was, `Store/Messages.hs:2607-2622`; the folded text is the same). The cost is one local call for each change of a message that a person extended, up to 7 for the parts of one message.

| State | Event | Next state |
|---|---|---|
| Folded | tap on "Read more" | Extended; the top of the item stays where it was |
| Extended | the item is updated | Extended, with the whole text loaded again |
| Extended | another chat is opened, or the chat is closed | the state is discarded; Folded on the next opening |
| Folded or Extended | tap on the expand icon | unchanged; the full-screen view loads the whole text |

## 4. Flows

### 4.1. Sending a new long text

```mermaid
sequenceDiagram
  participant A as App
  participant C as Core: Commands.hs
  participant I as Core: Internal.hs
  participant S as Store
  participant G as Agent
  A->>C: APISendMessages, a text of 40 KB
  C->>C: prepareMsgs, as now
  C->>I: newTextEvents for each item
  I->>I: a new PartsId; splitText fits text: 3 parts
  I-->>C: XMsgNew head, XMsgPart 2, XMsgPart 3; the state
  C->>I: sendDirectContactMessages / sendGroupMessages: the events of all items
  I->>S: createSndMessages: 3 messages, each with its tag
  I->>G: sendMessagesB, one call: the head's batch with notification, the parts' without
  C->>C: groupByItem
  C->>S: saveSndChatItems: one item, its state, the head and parts linked
  C-->>A: CRNewChatItems, one item
```

A text that fits one message by today's check (`Store/Messages.hs:248-249`) is sent as one message, as today. A longer text is split by `fits k p`, which encodes the message of part `k` with text `p` by `encodeChatMessage` (`Protocol.hs:1056`) with a shared message ID of the generated length, and is True for the JSON body `b` when:

```
length b + maxSignaturePrefix <= maxEncodedMsgLength
with pqSupport On:  length b + maxSignaturePrefix <= maxEncodedMsgLengthPQ
                    or length (compressedBatchMsgBody_ b) + maxSignaturePrefix <= maxEncodedMsgLengthPQ
```

These are the checks of delivery: a batch of one element is the element itself (`Messages/Batch.hs:133`), and `compressToLimit` (`Library/Internal.hs:2557-2562`) compresses a body over the limit of a call with a post-quantum connection (`:2640`) by `compressedBatchMsgBody_` (`Protocol.hs:1124-1125`). `maxSignaturePrefix` is the length of the signature prefix of `encodeBatchElement` (`Messages/Batch.hs:46-49`) with one Ed25519 signature; every head, part and edit leaves room for it, signed or not, and history adds the prefix of a forwarded element within `maxForwardBatchLength` (`Protocol.hs:1002-1003`). Part 1 is measured with `olderAppsText` appended. Boundaries are part 1's (section 7): before the last line break that fits, after the last space, between characters, and never inside a character or before a combining mark; a part is never empty.

An item is saved when its head is sent. A part that is not created or not delivered is reported with the other send errors (`CEvtChatErrors`), and its delivery error sets the item's status, as an error of any message linked with the item does (`Library/Subscriber.hs:4229-4286`); recipients show it as lost by R21. Group statuses are created from the heads (`createMemberSndStatuses`, `Library/Commands.hs:5199-5215`), and later updates of each part message reach the item through `chat_item_messages`.

### 4.2. Receiving parts, direct and group

```mermaid
sequenceDiagram
  participant N as Agent
  participant R as Subscriber.hs
  participant P as Messages/Parts.hs
  participant S as Store
  participant A as App, plugin, bot
  N->>R: x.msg.new with parts {version 0, split {partsId, count 3}}
  R->>R: D30: skip parts on their way of the author
  R->>P: newLongText
  R->>S: saveRcvChatItem': part 1; the mentions of the whole text; setCIPartsState
  R-->>A: newChatItems, msgParts {count 3, received 1}
  N->>R: x.msg.part 2
  R->>S: getGroupCIIdByPartsId, getMsgPartsState
  R->>P: placePart
  R->>S: update content and text, link the message; setCIPartsState
  R-->>A: chatItemUpdated, received 2
  N->>R: x.msg.part 3
  R->>P: placePart: none on its way
  R->>S: update; mentions of the whole text
  R-->>A: chatItemUpdated, received 3: the plugin passes the prompt
```

- Item updates by parts are made by `updateDirectChatItem'` and `updateGroupChatItem` (`Store/Messages.hs:2600`, `:2811`), not edited and with the part's message linked, followed by `setCIPartsState`; they emit `CEvtChatItemUpdated` (`Subscriber.hs:2168`, `:2473`) without a new notification, and are not versions in `chat_item_versions`.
- Mentions (G2): a head of more than one part states the mentions of the whole text, so its item is created with `rcvCIMentions` of all the names it states, and its `userMention` follows today's rules (`Library/Internal.hs:3116-3124`), with one notification for the head (R3). When no part is on its way, because the last part is placed or the parts are marked lost, the mentions are resolved again with the received text by `getRcvCIMentions`, and `updateGroupCIMentions` and `updateGroupCIUserMention` (`Store/Messages.hs:2865`, `:2881`) remove a name that the text does not contain. The head's notification counts the names that the head states, up to `maxRcvMentions`, 5 (`Library/Internal.hs:121-122, 338-357`), as a text with that many mentions counts them today; the item keeps the mentions that its received text contains.
- A part is placed when the item of its sender and its `partsId` is in the chat (`getGroupCIIdByPartsId`, section 2.2): the same member for a member's item, and no member or an owner for an item of the channel, as `groupMessageUpdate` checks (`Library/Subscriber.hs:2429-2434`).

### 4.3. Channels and groups through admins

```mermaid
sequenceDiagram
  participant O as Author's core
  participant R as Relay's or admin's core
  participant M as Member's core
  O->>O: in a channel, relays below msgPartsVersion: CEMsgPartsRelays
  O->>R: head, parts 2..n, one call
  R->>R: head: item created, task of the item
  R->>M: forwarded head
  R->>R: part k: placed, task with the item's context
  R->>M: forwarded part k
  Note over O,M: groups without relays: the parts also wait as pending messages for M at the author's core
  O->>M: the members connect: pending parts, sent directly
  Note over M: a part already placed is a duplicate (createNewRcvMessage)
```

- `groupMessagePart` returns `infoToDeliveryContext` of the item's scope, as `groupMessageFileDescription` does (`:2050`); a relay forwards a part when it is placed. `groupMessageEdit` returns the context whenever the item is found and the sender may edit it, so that relays forward each edit (R9). A part or an edit whose signature fails is not forwarded, as a message whose signature fails gets no delivery task today (`Library/Subscriber.hs:1068, 4186-4188`).
- An admin of a group without relays forwards parts and edits as it forwards `x.msg.update` (`memberSendAction`, `Library/Internal.hs:2903`). An admin stops forwarding an author's messages to a member once the two connect (`xGrpMemCon`, `Library/Subscriber.hs:3824-3829`; delivery jobs select `MRIntroduced` members, `:4576`), so parts still waiting at the admin are not forwarded then. The author's core also stores the parts as pending messages of each member it leaves to the admin (section 2.3), and sends them when the member's connection is ready (`Library/Subscriber.hs:900`). A part received both ways is a duplicate, discarded by `createNewRcvMessage` (`Store/Messages.hs:315-325`); as for any message received both ways today, the member then sends `x.grp.mem.con` to the admin (`Library/Internal.hs:3005-3013, 3030-3038`) and its core reports an error that only the terminal app's tests show (`View.hs:2976-2978`). The cost: the parts of a long message are sent twice to a member not yet connected to its author, up to 7 duplicates, without notification.
- Heads are not stored as pending. Deleting an item deletes its message rows (`deleteChatItemMessages_`, `Store/Messages.hs:2679-2691`), when the member deletes it, a moderator removes it fully, or it expires, so a second copy of its head would not be a duplicate and would create the item again; a part creates no item. So a removed long message is never received again.
- Parts are placed only after their head. When the admin forwards the head shortly before the members connect, the pending parts can arrive before it and are not placed; the parts that the admin forwarded before the connection follow the head and are placed. Parts that neither route delivers stay on their way, as the author's later messages come on the members' own connection (R21).
- In channels, relays forward the author's own messages, so every relay forwards the same parts of the same sending; a subscriber keeps the first copy of each (`Library/Internal.hs:3026-3029`).

### 4.4. Edits

```mermaid
sequenceDiagram
  participant A as App
  participant C as Commands.hs: APIUpdateChatItem
  participant I as Internal.hs: editTextEvents
  participant R as Recipient's Subscriber.hs
  A->>C: new text of an item with a parts state
  C->>I: the item's text and state, MsgEditFields
  alt splices fit one message, are shorter than the text, and the whole text is not required (2.3)
    I-->>C: x.msg.edit version + 1, signed when the head is
    C->>R: one message
    R->>R: applyEdit with the message's route
  else
    I-->>C: x.msg.update with parts version + 1, x.msg.part 2..n
    C->>R: one call
    R->>R: replaceText
  end
```

What the recipient does for each outcome of `applyEdit`:

```
EOApplied lt   update content and text, edited; addInitialAndNewCIVersions (Store/Messages.hs:2641);
               mentions of the new text; a signed edit added by addChatItemSignedMsg, for history; setCIPartsState
EOSkipped lt   setCIPartsState: the red pencil
EOIgnored      nothing
```

An `x.msg.edit` for an item without a parts state is `EOSkipped` of a new state at version 0, as the item's text is not the text the splices were made from (an older admin forwarded its head without parts). `requireVerifiedEdit` (`Library/Subscriber.hs:2439-2446`) applies to `x.msg.edit` as to `x.msg.update`, and to parts with text (section 2.4). An `x.msg.update` without `parts` for an item with a state is applied as now, and the state is removed.

### 4.5. History

`sendHistory` (`Library/Internal.hs:1421`) sends each long item as its messages, after the item's message today (`processContentItem`, `:1535-1567`):

```
an unsigned item:
  historyParts lt == Just h, and the re-encoded head fits (otherwise: below)
                              -> the head re-encoded with part1 h <> olderAppsText (part1 h) and parts {version, split h},
                                 and an x.msg.part for each part of h: its text, or Nothing for a lost part
  otherwise                   -> newTextEvents with partsOn and the item's version: a new PartsId
a signed item, in original bytes, as its stored signed message is sent now (:1551-1555):
  its head, item_msg_body       -> as now
  getChatItemSignedMsgs         -> its received parts and its edits by splices, in the order received (section 4.6)
  its last part, when lost      -> an unsigned x.msg.part without text: a lost part before a received part is marked
                                   lost by that part, as at any recipient
mentions                         -> the item's mentions with their names as received: updatedMentionNames (:1543) is not applied
parts of an unsigned item        -> ChatMessage senderVRange Nothing, as file descriptions are sent (:1566)
```

A new member verifies the head, each part and each edit of a signed item on its own, and applies the edits in order, as any member did; each message keeps its signature, as no relay re-encodes it.

- A part is placed only on the head of its sender and `partsId`, so the parts of two relays' new splits are never joined; the received parts are the same in every relay.
- A lost part is sent without text, so a new member shows it as lost in the same place, also after the last received part; parts still on their way at the relay are not sent, and the author's parts that the relay forwards later are placed on the same head, with the author's `partsId`.
- The re-encoded head fits when `encodeChatMessage maxEncodedMsgLength` encodes it (`Protocol.hs:1056`): it contains part 1 of the author's head, which left room for a signature, while the relay's quote, file invitation and version range can differ. When it does not fit and the item is complete, the item is split again by `newTextEvents`, whose `fits` measures the relay's own head, so `batchElements` (`:1432-1433`) never drops a head and keeps its parts. When it does not fit and the item has lost parts or parts on their way, the item is not sent in history, and is reported as an oversized history message is today (`:1432-1433`), as a new split would show the item as complete, without its lost parts and with its parts on their way missing.

### 4.6. Signatures

- Each message of a signed sending is signed on its own (D49): the head, each part and each edit, by `signableContent` (section 1.1) and `PartsSending.signed` (section 1.5). The recipient verifies each when it arrives, as any signed message: one whose signature fails is rejected before it is handled (`Library/Subscriber.hs:4186-4188`).
- A part with text is placed on a verified head only when it is verified (section 2.4), so every received part of a verified item is verified. The item's verified mark, the head's, therefore holds for its received text while parts are on their way and after a part is lost; the apps, the terminal app and `messageSigned` are unchanged.
- The head is stored as now: `msg_signed` verified (`Store/Messages.hs:578`), its signed bytes in `item_msg_body`. Each placed part and each applied edit by splices is added by `addChatItemSignedMsg`, for history (section 4.5), at the recipient and at the author, whose own items are in the history an admin sends (section 2.5). An edit with the whole text stores its head by `updateChatItemSignedMsg`, which deletes the rows of the previous text, and its parts are added.
- The rows of a signed item are bounded at the sender: splices only while the edits since the whole text are fewer than the parts, and the whole text at the end of a live message (section 2.3). So an item has at most its parts and as many edits as rows, and history sends at most twice its parts and its head.
- A signed edit of an unsigned item carries the whole text (section 2.3), so its head is signed and verified, and the item becomes signed at the sender and at the recipients, as a signed `x.msg.update` makes it today.
- Every message of a long text leaves room for a signature, signed or not (section 4.1), so signing does not change the split.

### 4.7. Forwarding

```mermaid
flowchart LR
  P["APIPlanForwardChatItems"] --> FF{"a file issue, as now"}
  FF -->|"yes"| FILE["today's file confirmations, with Download for files not received"]
  FF -->|"no"| W{"an item with parts on their way"}
  W -->|"yes"| FW["FCPartsOnWay: Wait / Forward now"]
  W -->|"no"| SK{"an item with lost parts"}
  SK -->|"yes"| FS["FCPartsSkipped: Cancel / Forward"]
  SK -->|"no"| GO["no confirmation"]
```

The core returns one confirmation (`Library/Commands.hs:1087-1101`), so file issues come first and keep today's alerts and actions: Download for files not received (Kotlin `views/chat/ChatView.kt:3799`), and Forward, which forwards the received text of an item with parts as it is. The parts' alerts are shown when no file issue applies. The parts' alerts do not add the line "Forward messages without files?" (`:3782-3784`). A forwarded item is sent with its received text, read whole from the store, and is split as a new text (R6); a lost part leaves nothing in it (D47).

### 4.8. The fold

```mermaid
sequenceDiagram
  participant A as App
  participant M as Core: Mobile.hs
  participant C as Core: commands, events
  A->>M: /_fold 24 16 32 8 4 (80 on desktop), at the start
  M->>C: APISetFoldSettings: foldSettings := Just
  A->>M: /_get chat, /_get chats, other commands
  M->>C: execChatCommand
  C-->>M: the response, with whole items
  M-->>A: foldChatResponse: each long text folded with the numbers, a silent one with its own
  C-->>M: events, with whole items
  M-->>A: foldChatEvent
  A->>M: /_get item: Read more, the expand icon, Copy, Share, Edit
  M-->>A: CRChatItem, whole
```

**The core.** `chatSendRemoteCmdRetry` (`Mobile.hs:393-394`) and `chatRecvMsg` (`:396-402`) read `foldSettings` and, when it is `Just`, apply `foldChatResponse` and `foldChatEvent` to the result before `J.encode`. The apps call these functions through the FFI, and so do the libraries for Node.js and Python (`packages/simplex-chat-nodejs/src/core.ts`, `packages/simplex-chat-python/src/simplex_chat/core.py`); bots and the Claude Code plugin set no numbers and get whole texts, as before. The terminal app and its WebSocket server do not call them. The core reads and parses items as now. The fold counts lines of the parse up to `maxLines + 1` counted lines; for a folded item, `hasChainAddress` (`TextFold.chainAddress`) also tests the format of each segment of the whole parse, a cost linear in the number of segments, without reading the text again.

A desktop that controls a phone sends its commands to the phone's core, which returns whole responses and events (`Remote.hs:552-562`); the desktop's core decodes them (`Remote/Protocol.hs:142-151`) and folds them in its own `chatSendRemoteCmdRetry` and `chatRecvMsg`, with its own numbers. The iOS notification extension runs a core of its own (`SimpleX NSE/NotificationService.swift:902`), without numbers, so its items are whole, and its notification text is cut as below.

**Counting lines**, in `foldMarkdown`, the fold of the Read more plan moved to the core: characters are Unicode characters.

```
fts = formattedText of the parse, or [FormattedText Nothing t] for a plain text
-- the lines of the drawn text, read segment by segment, each with its start: a segment and an offset;
-- a line is unwrapped when it starts inside a code block's content, or inside a table from its header's first cell to
-- its last row's last cell: the apps draw such lines without wrapping
width(l)    = l is unwrapped ? 4 * lineChars : lineChars       -- a long unwrapped line counts as several lines
lineCost(l) = max 1 (ceil (length l / width l))
srcMax      = maxLines * 4 * lineChars                         -- a text of more source characters is folded
srcShown    = shownLines * 4 * lineChars                       -- the shown part has at most this many source characters
src(f)      = length (markdownText f)                          -- a segment's source characters: a hyperlink with its address

foldMarkdown l drawn t pm:
  used = 0; cut = Nothing
  for each line l of fts:                     -- reading stops at the return below
    c = lineCost l
    when cut == Nothing && used + c >= shownLines: cut = cutIn l used c
    used += c
    when used > maxLines: return Just (shown (keep fts (earlier cut (srcCut fts))))
  when length t > srcMax: return Just (shown (keep fts (earlier cut (srcCut fts))))
  return Nothing

srcCut fts:                                   -- Nothing when the source of fts is at most srcShown
  i = the segment in which the sum of src reaches srcShown; s = the sum of src of the segments before it
  segment i is one that segmentAt keeps whole or cuts before -> (start of segment i, mark)
  otherwise -> q = start of i + (srcShown - s), moved to a space and before combining marks as cutIn moves it; (q, mark)

earlier a b: the cut at the smaller position; Nothing when both are Nothing

cutIn l used c:
  used + c == shownLines -> (the end of l, no mark)                      -- after a whole line
  otherwise ->                                                           -- inside a line: "…"
    q = start of l + (shownLines - used) * width l
    q = the position of the last space in (q - width l, q], else q          -- the space is dropped
    q = q - 1 while the character at q is a combining mark
    (q, mark)

segmentAt fts p = (i, o): segment i is the first segment with start <= p < end, o = p - start;
  o = 0 when segment i is a markup segment, and when its format is not one of
  none, bold, italic, strikeThrough, snippet, secret, small, colored      -- links, mentions, commands are kept whole or cut before
  -- for these formats the drawn text is the segment's text, so o is an offset in both

keep fts (p, mark):
  (i, o) = segmentAt fts p
  when mark and the kept part of p's line has no text outside markup:    -- the line starts with a link at the cut
    p's line is the first line and the src of fts[0 .. i] is at most srcShown -> the link is kept whole:
      mark = the line goes on after segment i; (i, o) = (i + 1, 0)
    p's line is the first line -> the cut stays before the link
    otherwise -> the cut moves to the end of the line before: (p, mark) = (p's line start - 1, no mark); (i, o) = segmentAt fts p
  kept = fts[0 ..< i] + (o > 0 ? [FormattedText (format of fts[i]) (prefix o of fts[i])] : [])
  n = length kept
  kept += [FormattedText Nothing "…"] when mark
  blocks = mapMaybe (cutBlock n mark) of the parse's blocks; the blocks after the first block with from >= n are not read

cutRange n mark r:
  from r >= n                          -> Nothing
  mark && from r <= n - 1 && to r >= n -> Just (SegmentRange (from r) (n + 1))           -- includes "…"
  otherwise                            -> Just (SegmentRange (from r) (min (to r) n))

cutBlock n mark b:
  Paragraph, Heading, Quote, CodeBlock -> the block with cutRange of its content, or Nothing
  Rule m                               -> from m < n ? Just b : Nothing
  List entries                         -> entries with cutRange of their content, children cut alike; Nothing when none is left
  Table header rows                    -> header cells and row cells by cutRange, empty rows dropped; Nothing when the header is empty
  UnknownBlock                         -> Just b

shown (kept, blocks):
  a plain text -> (T.concat of the kept texts, ParsedMarkdown Nothing Nothing)
  otherwise    -> (T.concat (map markdownText kept), ParsedMarkdown (Just kept) (nonEmpty blocks))
```

The width of an unwrapped line, 4 lines' worth, limits what a folded message loads when its code lines or table rows are long: a text of 16 code lines of 7,500 characters would otherwise be sent whole. The source bound limits it when little of the text is drawn: a hyperlink is drawn as its text (`drawnText`, section 2.7), so `[hi](<an address of 100 KB>)` is one line, and it is folded by its source and shown as "…". A text of at most `maxLines` lines draws at most `srcMax` characters, so the bound folds it only when its link addresses and marks make its source longer. So an unfolded text has at most `srcMax` source characters, 3,072 on phones and 7,680 on desktop, and a shown part at most `srcShown` and the mark, 2,048 and 5,120; a silent one 1,024 and 2,560, and 512 and 1,280. A plain text has no blocks: its lines are its `\n`-separated lines, all wrapped. A chat card counts the line of the link at the end of its text, which the apps remove from the text and draw as the card (`views/chat/item/TextItemView.kt:839-856`); when the card is folded, the link is cut off with the rest, and the apps' removal leaves the text as it is.

**What the apps draw.** The item that the core sends is drawn as now, from its text, formatted text and blocks; a folded item, `meta.isFolded`, is drawn with "Read more" on a line of its own, from `withReadMore` of its text, and with the expand icon in its top right corner (D52).

Kotlin, `views/chat/item/FramedItemView.kt`:
- `itemText(ci)` is the expression at `:503`, which `CIMarkdownText` uses in its place. `itemShownText(ci)` is `ShownText(fts, ci.markdownBlocks)` with `fts = ci.formattedText ?: FormattedText.plain(itemText(ci))`, and for an `MCChat` item `stripFormattedTextLink(fts, link) ?: emptyList()` (`views/chat/item/TextItemView.kt:844-856`, which returns null for an empty result).
- `FramedItemView`: `val ctx = LocalItemContext.current`; the drawn item is `ctx.whole?.let { ci.withWholeText(it) } ?: ci`; `val foldedText = ctx.readMore?.let { remember(ci.formattedText, ci.markdownBlocks, itemText(ci)) { withReadMore(itemShownText(ci), readMore) } }`, with `readMore = stringResource(MR.strings.whats_new_read_more)`.
- Each of the nine calls of `CIMarkdownText` (`:242, 408, 419, 425, 431, 440, 456, 465, 467`) passes `foldedText`; their `onLinkLongClick` is unchanged, so a long press on "Read more" in a caption does what a long press on a link in a caption does now: nothing (`:242, 408, 419, 425, 456` keep its default `{}`).
- `CIMarkdownText(..., foldedText: ShownText?)`: the drawn item is `ci.copy(formattedText = foldedText.formattedText, markdownBlocks = foldedText.markdownBlocks)` when `foldedText != null`; `bases` (`:504`) are computed from the drawn item; `MarkdownText(..., onReadMore = ctx.readMore)`.

Kotlin, `views/chat/item/TextItemView.kt`:
- `MarkdownText`: `onReadMore` is passed to each `MarkdownText` of the block layout (`:235-249`).
- The `MODAL` tap (`:541-545`): `if (modal.modalName == Format.Modal.Message) onReadMore?.invoke() else openMarkdownModal(modal)`.
- The long press (`:502-511`) also calls `onLinkLongClick("")` on a `MODAL` annotation: in a text, report, link or unknown message it opens the message menu (`views/chat/item/ChatItemView.kt:129`).
- `withReadMore(text, readMore)`: with blocks, `fts + [FormattedText("\n", Markup(LineBreak)), FormattedText(readMore, Modal("message", ""))]` and `blocks + [Paragraph(SegmentRange(count - 1, count))]`; without blocks, `fts + [FormattedText("\n"), FormattedText(readMore, Modal("message", ""))]`.

Kotlin, `views/chat/ChatView.kt`:
- `:1828`, beside `revealedItems`: `extendedItems = rememberSaveable(chatInfo.id, stateSaver = serializableSaver()) { mutableStateOf(setOf<Long>()) }` and `wholeItems = remember(chatInfo.id) { mutableStateOf(mapOf<Long, ChatItem>()) }` (section 3.4): a rotation restores the first, the second is loaded again, and another chat resets both. The Android activity handles only `uiMode` (`apps/multiplatform/android/src/main/AndroidManifest.xml:62`), so a rotation recreates the composition.
- `:2489`: `ItemContext(selectionIndex = index, readMore = if (item.meta.isFolded && whole == null) readMore else null, whole = whole)`, with `whole = wholeItems.value[item.id]?.takeIf { item.meta.isFolded }` (section 3.4) and `val readMore = remember(item.id) { { withBGApi { apiGetChatItem(...)?.let { w -> withContext(Dispatchers.Main) { listState.value.keepTopOfRow(mergedItems.value, item.id); extendedItems.value += item.id; wholeItems.value += item.id to w } } } } }`: the scroll request and the growth of the row in one main-thread block, as master changes chat state (`model/SimpleXAPI.kt:3906-3911`).
- In the row, `LaunchedEffect(item) { if (item.id in extendedItems.value && item.meta.isFolded) apiGetChatItem(...)?.let { wholeItems.value += item.id to it } }`: an update of an extended item, and its first drawing after a rotation, load its whole text again.
- `keepTopOfRow(items, id)`, beside `keepTopRowInPlace` (`:2611-2622`), as it keeps a row's top edge: `i = items.indexInParentItems[id]`; the visible row of `i`; when `i < items.items.lastIndex`, `requestScrollToItem(i + 1, -(row.offset + row.size))`. At the next measure, the row above keeps its place, and the extended row grows downward. The oldest loaded row, `i == items.items.lastIndex`, has no row above it: `keepTopOfRow` records its top, `row.offset + row.size`, and after the next measure, when the row's new size is known, `requestScrollToItem(i, -(top - newSize))`, which places its top where it was, so it also grows downward (R25).

iOS:
- `Shared/Views/Chat/ChatItemView.swift`: the environment keys `ReadMore` (nil) and `WholeItem` (nil), as `Revealed` (`:17-19, 30-33`).
- `Shared/Views/Chat/ChatView.swift`: `@State var extendedItems: Set<Int64> = Set()` and `@State var wholeItems: [Int64: ChatItem] = [:]` beside `revealedItems` (`:50`), both set empty in `onChange(of: chatModel.chatId)` (`:368-372`); a closed chat discards the view, since it exists only while `chatModel.chatId` is set (`Shared/Views/ChatList/ChatListView.swift:647-657`). `ChatItemWithMenu` (`:1736`) gets `readMore: ci.meta.isFolded && wholeItems[ci.id] == nil ? { readMore(ci) } : nil` and `wholeItem: ci.meta.isFolded ? wholeItems[ci.id] : nil`, and `chatItemWithMenu` (`:2287`) adds `.environment(\.readMore, readMore)` and `.environment(\.wholeItem, wholeItem)` beside `.environment(\.revealed, revealed)` (`:2314`), and `.task(id: ci) { if extendedItems.contains(ci.id) && ci.meta.isFolded { wholeItems[ci.id] = try? await apiGetChatItem(...) } }`.
- `ChatView.readMore(ci)`: `wholeItems[ci.id] = try await apiGetChatItem(...)`, `extendedItems.insert(ci.id)`, `updateItemsKeepingTop(of: ci.id, scrollView, mergedItems.boxedValue.items)`.
- `updateItemsKeepingTop`, a file-scope function beside `updateItemsKeepingPosition` (`:3495-3510`): `y0` = the top of the item's visible cell (`scrollView.listState.visibleItems`, by `item.newest().item.id`); `scrollView.updateItems(items, true)`; when the cell was visible, `scrollView.scroll(by: y1 - y0, animated: false)`, where `y1` is its new top. `updateCell` changes only a cell's height (`Shared/Views/Chat/EndlessScrollView.swift:77-80`); `adaptItems` then moves the newest cell up when it is the first visible one (`:369-371`), keeps the origin of another first visible cell (`:377-424`), and stacks the cells above the first visible one upward from it (`:425-435`). The scroll by `y1 - y0` restores the top in each of the three cases, and is 0 when the top did not move.
- `Shared/Views/Chat/ChatItem/FramedItemView.swift`: `itemText(ci)` is the expression at `:423`, which `ciMsgContentView` uses in its place; `itemShownText(ci)` as in Kotlin, with `stripFormattedTextLink(fts, link) ?? []` for `.chat` (`MsgContentView.swift:1219-1229`). The drawn item is `wholeItem.map { chatItem.withWholeText($0) } ?? chatItem`; when `readMore != nil`, `withReadMore(itemShownText(chatItem), NSLocalizedString("Read more", comment: "profile description teaser"))` is drawn through `msgContentView: { framedMsgContentView(...) }` (`:129`) by `ciMsgContentView` and `ciFileView` (`:460-467`), with `openModal: { if case .modal(Format.modalMessage, _) = $0 { readMore?() } }`.
- `Shared/Views/Chat/ChatItem/MsgContentView.swift`: `msgTextView` (`:204-211`) passes `openModal` to `msgTextResultView`, which handles `.modal` taps (`:243-255, 342-343`).
- A tap on "Read more" in a failed message also shows its status alert, as a tap on a link in it does now: both are simultaneous gestures (`MsgContentView.swift:272`, `FramedItemView.swift:147-155`).
- The numbers are sent once, at the start of the chat, beside `/_files_encrypt` (Kotlin `platform/Core.kt:154`, iOS `Shared/Model/SimpleXAPI.swift:2393`): 24 and 16 lines for every layout (D46), 8 and 4 for silent messages (D51), and 32 characters on phones and 80 on desktop (Kotlin `appPlatform.isDesktop`). A change of the layout sends nothing and reloads nothing. The iOS share extension also sends them at its start, beside `/_files_encrypt` (`SimpleX SE/ShareModel.swift:198`), as its list of chats contains each chat's last item (`SimpleX SE/ShareAPI.swift:51-55`): 24, 16, 32, 8 and 4. The extension has its own commands (`SEChatCommand`, `SimpleX SE/ShareAPI.swift:118`): `apiSetFoldSettings` and `apiSetSendMsgParts` are added there, with their strings, as `apiSetEncryptLocalFiles` is (`:125, 139`).

**The expand icon** (D52) is drawn when the item in the chat is folded, drawn folded or extended: in the top trailing corner of the text's box, on a line of its own above the text, 18 dp (pt) high, in the link colour. Its touch area is a square of 48 dp (44 pt) whose top trailing corner is the corner of the text's box, padding included, so the area stays inside the item in both layouts, and covers the icon's line and the end of the text's first line. A quote, a forward header, an image or a link card above the text stays above the icon. One function draws the text's box for every kind of content, so the icon is added once: `CIMarkdownText` in Kotlin and `ciMsgContentView` in iOS, nine calls each (Kotlin `views/chat/item/FramedItemView.kt:242, 408, 419, 425, 431, 440, 456, 465, 467`; iOS `Shared/Views/Chat/ChatItem/FramedItemView.swift:198, 214, 220, 225, 229, 239, 243, 248, 465`).

Kotlin, `views/chat/item/FramedItemView.kt`, `CIMarkdownText` (`:508-531`):
- `val folded = ctx.readMore != null || ctx.whole != null`, from `LocalItemContext`: `readMore` is set for a folded item drawn folded, `whole` for an extended one (`views/chat/ChatView.kt:2489`, this section); `ci.meta.isFolded` does not serve, as `ci` can be the whole copy, which has no `textFolded`.
- The padded `Box` (`:508-514`) is placed in an outer `Box`; when `folded`, `MarkdownText(..., modifier = Modifier.padding(top = 18.dp))` (`views/chat/item/TextItemView.kt:199`), and after the padded box:
  ```kotlin
  if (folded) {
    val label = stringResource(MR.strings.full_screen_view)
    Box(Modifier.align(Alignment.TopEnd).size(48.dp).clickable(role = Role.Button, onClick = { showFullMessage(chatsCtx, chat, ci) }).semantics { contentDescription = label }) {
      Icon(painterResource(MR.images.ic_open_in_full), null, Modifier.align(Alignment.TopEnd).padding(top = top + 2.dp, end = end).size(14.dp), tint = MaterialTheme.colors.primary)
    }
  }
  ```
  with `top` and `end` the top and end padding of the text's box: `bubbleTextBoxPadding()` in the classic layout, `terminalTextTop(ci)` and `CHAT_ITEM_TEXT_PADDING` in the terminal layout (`:510-512`).
- The area wins over the text's pointer input: it is the later child of the outer `Box`, and Compose tests siblings from the last placed and stops at the first one hit (`InnerNodeCoordinator.hitTestChild`, `zSortedChildren.reversedAny`; Compose UI 1.8.2, `apps/multiplatform/gradle.properties:36`). Inside the bubble's `combinedClickable` (`views/chat/item/ChatItemView.kt:333-340`), the inner `clickable` takes the tap.
- The meta reserve is unchanged by the icon: `MarkdownText`, `metaReserveCopy` and `reserveSpaceForMeta` get no parameter for it.
- New resource `moko-resources/images/ic_open_in_full.svg`: Material Symbols `open_in_full`, 22 by 22, viewBox `0 -960 960 960`, as the other icons; new string `full_screen_view`, "Full screen", in `moko-resources/base/strings.xml`.

iOS, `Shared/Views/Chat/ChatItem/FramedItemView.swift`:
- `ciMsgContentView` (`:422-458`): when `chatItem.meta.isFolded`, of the item in the chat, folded also while it is extended, `.padding(.top, 18)` before the vertical padding (`:447`), and after the horizontal padding (`:449`) `.overlay(alignment: .topTrailing) { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption).foregroundColor(theme.colors.primary).padding(.top, top + 2).padding(.trailing, 12).accessibilityHidden(true) }` and `.anchorPreference(key: ItemIconBounds.self, value: .bounds) { [.expand: $0] }`, with `top` the text's top padding: 6, or `terminalTextTopGap(ci)` in the terminal layout (`:447-448`).
- The tap: the status alert of the item is a simultaneous tap gesture on the whole item view (`:147-155`), and a simultaneous gesture fires together with the gestures of the views inside it (Apple, `View.simultaneousGesture(_:including:)`), so the tap targets of the icons are placed outside that view. The `if`/`else` of the status alert (`:147-158`) is wrapped in a `Group`, followed by `.overlayPreferenceValue(ItemIconBounds.self) { icons in if !icons.isEmpty { GeometryReader { g in targets } } }`, so that items without these icons get no `GeometryReader`: for each icon in `icons`, `Color.clear.contentShape(Rectangle())` of 44 by 44 pt. The expand icon's target has its top trailing corner at the corner of the text's bounds, `.accessibilityLabel("Full screen")` and a tap that shows the full-screen view: `weak var sheet: UIViewController?; sheet = showAppSheet { FullMessageView(chat: chat, im: im, chatItem: chatItem, close: { sheet?.dismiss(animated: true) }).environmentObject(theme).environment(\.chatLayout, chatLayout) }`. The reference is weak, as in `showClosableAppSheet` (`Shared/Views/Helpers/AppSheet.swift:53-63`): the sheet holds `close`, so a strong one would keep every closed sheet. The lost part's target is below.

**The full-screen view** shows the whole text of the item as the chat draws it. On each draw, `fullMessage(the chat's items, the item as opened)` decides, in both apps:

```
fullMessage(items, opened):
  item = the item of items with opened's id, else -> Closed
  item.meta.itemDeleted != null && (opened.meta.itemDeleted == null || item.isDeletedContent) -> MarkedDeleted(item)
  otherwise -> Text(item)
```

- `Text`: the whole copy of the item, loaded by `apiGetChatItem` when the view opens and again on each new value of the chat's item, drawn as in the chat: `itemText` and `itemShownText`, mentions, the user's member id, chain-address links with `messageSigned`, commands that send as in the chat, the chat's layout and theme; Copy is shown and copies the whole text. Until the whole copy is loaded, the chat's item is drawn.
- `MarkedDeleted`: the chat's `MarkedDeletedItemView`, revealed, as the chat draws it when the item is not revealed or its content is deleted (Kotlin `views/chat/item/ChatItemView.kt:316`, iOS `Shared/Views/Chat/ChatItemView.swift:78`); Copy is not shown, as the chat offers no Copy for it (Kotlin `ChatItemView.kt:563-575`).
- `Closed`: the view closes, at the first draw too.

Kotlin, `views/chat/item/TextItemView.kt`, beside `showFullProfileDescription` (`:75-96`): `ModalManager.center.showModalCloseable(id = FULL_MESSAGE, endButtons = { Copy }) { close -> ... }` (`views/helpers/ModalView.kt:136-140`); on desktop an open `FULL_MESSAGE` is closed first (`isTopModalOpen`, `:126`). Its content provides `LocalChatLayout` and `LocalBubbleLayout` as `views/chat/ChatView.kt:272-273` and the chat's theme as `:278-282`, as `views/chat/ChatInfoView.kt:1303` does; the title is as item info's (`views/chat/ChatItemInfoView.kt:258`); the text is `MarkdownText` with the whole copy's text, commands as `views/chat/item/FramedItemView.kt:517`, `blockLayout = true`, body1 in 22 sp lines. Copy is the Markdown file viewer's button (`views/chat/item/MarkdownFileView.kt:170-194`) with the text's UTF-8 size and `maxSize` null; a message, at most about 120 KB, stays below its large-copy alert at 131,072 bytes (`:65`). `chatsCtx.chatItems` (`model/ChatModel.kt:448`) holds a `SnapshotStateList`; an update replaces the item at its index (`:777-804`), so the view is drawn again. On Android `ModalManager.center` is full screen; on desktop it is shown over the chat and closed when another chat is opened (`App.kt:391-424`).

iOS, `Shared/Views/Chat/ChatItem/MsgContentView.swift`, beside `FullProfileDescriptionView` (`:457-482`): `FullMessageView` draws `MsgContentView` with the whole copy (commands `:142`, `messageSigned` `:42`), `.environment(\.containerBackground, UIColor(theme.colors.background))`, as hidden secrets are painted with the container background (`:581, 665-666`), whose default is clear (`Shared/Views/Chat/ChatItemView.swift:21-23`); `ThemedBackground`; the title "Received message", "Sent message" or "Saved message"; Copy in the toolbar for `.text`. `Color.clear.onAppear { close() }` closes it for `.closed`, at the first draw too. `im` is the `ItemsModel` of the item view (`FramedItemView.swift:22`), which publishes each change of `reversedChatItems` (`Shared/Model/ChatModel.swift:74-107`). The chat's theme and layout reach the sheet through `.environmentObject(theme)` and `.environment(\.chatLayout, chatLayout)`, applied inside `showAppSheet`, whose own `AppTheme.shared` is outside them (`Shared/Views/Helpers/AppSheet.swift:35-40`).

**Copy, Share and Edit** of a folded item load its whole copy first: Kotlin `views/chat/item/ChatItemView.kt:432-474` (Share, `copyItemToClipboard` at `:452`, Edit at `:471-472` with `editingItem = cItem.withWholeText(whole)`), and the edit of the last message by the up arrow in an empty compose box on desktop, `ComposeView.editPrevMessage` (`views/chat/ComposeView.kt:1214-1220`, called from `apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt:166-167` through `views/chat/SendMsgView.kt:89`), which takes the last editable item of the chat, folded, and so loads it whole before it sets `editingItem`; the load is asynchronous (on a desktop that controls a phone, a round trip to the phone), so after it, on the main thread, the state is set only when the compose box is still empty and without context and preview, the condition that `editPrevMessage` checks first (`:1215`): an edit always starts from the whole text, as an edit sent from the shown part would replace the message with it. iOS: `Shared/Views/Chat/ChatView.swift:2651-2729` (`shareButton`, `copyButton`, `editButton`), its only places that set `editingItem` (`:2721`). An item drawn whole uses its whole copy, without loading. Forward is done by the core with the whole text. On desktop, a drag selection copies what is drawn: `getSelectedCopiedText` (`views/chat/TextSelection.kt:215-228`) reads the whole copies of extended items from `wholeItems` and the folded items as the core sent them, up to "…" (the offsets of "Read more" lie past their display parts); `SelectionHandler` (`:315-321`, called at `views/chat/ChatView.kt:2423`) takes `wholeItems`.

The signing notice of a forward is decided by the app from the forwarded items (Kotlin `views/chat/ComposeView.kt:146-153`, iOS `Shared/Views/Chat/ComposeMessage/ComposeView.swift:142-150`), and the core signs the forward when the whole text of any of them has a payment address (`Library/Commands.hs:5140`). A folded item has only the shown part, so its payment address can be below the fold; the check of a forwarded item becomes `hasChainAddress(it.formattedText) || it.meta.textFolded?.chainAddress == true` (iOS: `hasChainAddress($0.formattedText) || $0.meta.textFolded?.chainAddress == true`), so the notice is decided from the whole text, as the core signs, without loading whole copies into the compose state. The forward entry points are unchanged: the menu's Forward and the forward of selected messages (Kotlin `views/chat/ChatView.kt:653-656, 3758-3764`; iOS `Shared/Views/Chat/ChatItemForwardingView.swift:99-108`) put the items of the chat into the compose state, folded.

**Item info** shows each version from the core, folded as in the chat (`foldItemVersion`). A folded version is drawn with "Read more" (Kotlin `views/chat/ChatItemInfoView.kt:79-128`, iOS `Shared/Views/Chat/ChatItemInfoView.swift:277-306`); a tap loads it whole by `apiGetChatItemVersion` and shows it in place, until item info is closed; Copy and Share of a folded version load it whole first (Kotlin `:114-126`, iOS `:285-297`).

**Previews, quotes, the compose context and notifications** (R27): the chat list gets each chat's last item folded as in the chat, as `CRApiChats` and the events that replace a chat's preview item are folded alike (Kotlin `model/ChatModel.kt:599-627, 652-662`, iOS `Shared/Model/ChatModel.swift:735, 755`); a quote contains at most 1,000 characters, cut by the sender's core (section 2.3); the compose context draws the item of the chat, folded; the text of a notification is cut to 1,000 characters (Kotlin `platform/NtfManager.kt:48`: `hideSecrets(cItem, cInfo.isChannel).take(1000)`; iOS `SimpleXChat/Notifications.swift:77`: `String(hideSecrets(cItem, isChannel: cInfo.isChannel).prefix(1000))`), as the notification extension of iOS gets whole texts. Today the chat list, the quote and the compose context draw the whole text in 1 to 3 lines (Kotlin `views/chatlist/ChatPreviewView.kt:280-308`, `views/chat/item/FramedItemView.kt:68-113`, `views/chat/ContextItemView.kt:58-73`; iOS `Shared/Views/ChatList/ChatPreviewView.swift:205-225, 305-321`, `Shared/Views/Chat/ChatItem/FramedItemView.swift:359-384`, `Shared/Views/Chat/ComposeMessage/ContextItemView.swift:67-77`), and they still do.

**Other places.** Search results are loaded into the chat's items and drawn in the same list (`views/chat/ChatView.kt:2438`, `Shared/Views/Chat/ChatView.swift:1205-1211`), so they are folded as other messages; a match below the fold is shown after "Read more". The full-screen view of an image, a video, a file or a link preview with a caption shows the caption's text only. A new message is followed as today, by D4 and D6 of `plans/2026-12-06-ui-jump-live-bell/2-decisions.md`: the chat is at the bottom while the newest message is the lowest one visible, also when it is taller than the screen (Kotlin `views/chat/ChatView.kt:2577, 2586`, iOS `Shared/Views/Chat/ChatView.swift:3497, 3503-3505`), so a reader inside an extended newest message is moved to the new message.

**The lost-part icon** (D39, D52): a warning icon in the meta, beside the time, when `meta.partsLost`, Kotlin `ic_warning_filled` in `WarningOrange` and iOS `exclamationmark.triangle.fill` in orange, as the warning of a sent message's status (Kotlin `model/ChatModel.kt:4408`, iOS `SimpleXChat/ChatTypes.swift:4718`). In the terminal layout, LIVE of a live message stays left of the time (#8483), so it comes before the icon: LIVE, the icon, the time. A tap on the icon shows the alert of D47; its touch area, 48 by 48 dp (44 by 44 pt), is centred on it. The meta draws it from `meta.partsLost`, so no signature changes for it.

Kotlin, `views/chat/item/CIMetaView.kt`:
- `CIMetaText`, after LIVE (`:142-145`), before the time (`:146`):
  ```kotlin
  if (meta.partsLost) {
    Spacer(Modifier.width(4.dp))
    Box(Modifier.size(14.dp), contentAlignment = Alignment.Center) {
      Icon(painterResource(MR.images.ic_warning_filled), null, Modifier.size(14.dp), tint = WarningOrange)
      val label = stringResource(MR.strings.message_part_lost)
      Box(Modifier.requiredSize(48.dp).clickable(role = Role.Button, onClick = { AlertManager.shared.showAlertMsg(MR.strings.message_part_lost, MR.strings.message_part_lost_desc) }).semantics { contentDescription = label })
    }
  }
  ```
  The icon is drawn and laid out at 14 dp; `requiredSize(48.dp)` measures the touch area at 48 dp, centred on the icon, while the box reports 14 dp to the row. Without a clip between them, Compose hit-tests a child beyond its parent's bounds (`NodeCoordinator.hitTest`: a coordinator within its layer bounds and without pointer input tests its children).
- The private `reserveSpaceForMeta`, after LIVE (`:230-234`), before the time (`:235`): `if (meta.partsLost) { appendSpace(); spaces(iconSpace); space = whiteSpace }`, as `CIMetaText` draws it.
- The area wins over the text's pointer input: the meta is placed after the text, in the classic layout as the later child of the bubble's `Box` (`views/chat/item/FramedItemView.kt:279-482`), in the terminal layout after the content (`views/chat/item/TerminalItemView.kt:305-309`). The area is cut by the bubble's clip in the classic layout (`views/chat/item/ChatItemView.kt:331`).

iOS:
- `ciMetaText` (`Shared/Views/Chat/ChatItem/CIMetaView.swift`), after LIVE (`:181-185`), before the time (`:186`): `if meta.partsLost { appendSpace(); r = r + colored(Text(Image(systemName: "exclamationmark.triangle.fill")), colorMode.resolve(.orange)); space = separator }`, its colour resolved by the colour mode as every element of the meta is (`:79-92`), so that the transparent copy that reserves the meta's space draws no icon, and the meta over media keeps its inverted style.
- `CIMetaView`: when `meta.partsLost`, an overlay aligned to the trailing edge holds, in an `HStack(spacing: 0)`, clear copies of what `ciMetaText` draws from the icon to the end: the warning icon with `.anchorPreference(key: ItemIconBounds.self, value: .bounds) { [.lostPart: $0] }`, the separator, and the time when it is shown.
- Its target in the overlay of `FramedItemView` (above), drawn after the expand icon's: 44 by 44 pt around the icon's centre, cut to the item's bounds, with `.accessibilityLabel("Message part lost")` and a tap that shows the alert of D47. `ItemIconBounds.reduce` merges the dictionaries, keeping the first anchor of each icon.

When a message has both icons, they are at its two ends; their areas overlap only when it shows one line above "Read more", and there the warning's area, placed later, takes the tap. A tap elsewhere on the message is as now: the alert of its status or of a missing signature (Kotlin `views/chat/item/ChatItemView.kt:136-144`), and "Edit skipped" for a lost edit (D31).

### 4.9. A long text to a contact whose app is older

```mermaid
sequenceDiagram
  participant A as App
  participant C as Core: sendContactContentMessages
  participant K as Contact's older app
  A->>C: APISendMessages, a text of 3 parts
  C-->>A: CEMsgPartsContact {messages = 3}; nothing is sent
  A->>A: "Send as 3 messages?": Cancel or Send
  A->>C: Send: the same command with split=on
  C->>K: 3 x.msg.new, one ordinary message each
  C-->>A: CRNewChatItems, 3 items
```

The alert (D48, D50), as today's alerts with a contact's name: Kotlin `AlertManager.shared.showAlertDialogButtonsColumn(title, formatWithBoldName(text, contact.displayName))` (`views/helpers/AlertManager.kt:107-126`, `views/helpers/Utils.kt:120-125`), the name in bold as in the alerts of a contact's deletion (`views/chat/ChatInfoView.kt:258-260`), with Cancel and Send in a row as `showAlertDialog` draws them (`AlertManager.kt:146-165`); iOS a `UIAlertController` made by `alertController(_:message:actions:)` (`Shared/Views/Helpers/ShareSheet.swift:71-75`) and presented as `showAlert(_:message:actions:)` presents it (`:61-69`), a system alert without bold.

`apiSendMessages` and `apiForwardChatItems` wait for the choice: Send repeats the command with `split=on` and returns its items; Cancel returns a cancellation, distinct from a failure, which shows no error alert:

- Kotlin: a `CompletableDeferred<Boolean>` completed by Send, by Cancel and by `onDismissRequest` (`AlertManager.kt:107-126`), so that a tap outside the alert or Back acts as Cancel. `apiSendMessages`, `apiForwardChatItems` and the compose view's `send` (`views/chat/ComposeView.kt:628-658`) return `SendResult` (section 1.6); their callers are `ComposeView.kt:779, 1013` and `views/chat/item/FramedItemView.kt:539`. After Cancel the compose box keeps the composed message, as after a failed send (`ComposeView.kt:1020-1045`), without an error alert. A media series sends each attachment by its own call, with the text on the last (`:1002-1023`), so only the last call can be refused, and Cancel restores the last attachment with the text, as `constructFailedMessage` does (`:808-818`). The voice recording stays after Cancel, and a failed send removes it as today: the recording is copied to the file of the message, not moved (`:970`), and kept when it is encrypted (`:966`); after the result it is deleted on `Sent` and `Failed`, when today it is already gone, and kept on `Cancelled`; `send` removes the file of the message after `Failed` and `Cancelled` (`:656`).
- iOS: `processSendMessageCmd` (`Shared/Model/SimpleXAPI.swift:565-604`) awaits a `CheckedContinuation` resumed by the alert's Send and Cancel actions, as `cancelAlertAction` has no handler (`Shared/Views/Helpers/ShareSheet.swift:142`), and `apiSendMessages` and `apiForwardChatItems` return `SendResult` (section 1.6). On `.cancelled`, `sendMessageAsync` sets `inProgress` false and skips `clearState` (`Shared/Views/Chat/ComposeMessage/ComposeView.swift:1641-1649`), so the composed message stays; `send` removes the copies of images and files it made for the send (`:1810-1814`), which are saved again from the preview at the next send. The voice recording stays after Cancel, and a failed send removes it as today. An encrypted recording: `voiceCryptoFile` keeps the recording when it makes the encrypted copy (`:1735`); the recording is removed after `.sent` and `.failed` and kept after `.cancelled`, and `send` removes the copy after `.failed` and `.cancelled`. A plain recording is itself the file of the message (`:1729`): `send` removes it after `.failed`, as today, and keeps it after `.cancelled`.
- The iOS share extension shows the same alert. Its alert has the buttons that the share view gives it by the model's state (`SimpleX SE/ShareView.swift:70-81`), as `alertRequiresPassword` gives Ok and Cancel, since `ErrorAlert` keeps no buttons of its own (`SimpleXChat/ErrorAlert.swift:23-30`). On `CEMsgPartsContact`, `send` (`SimpleX SE/ShareModel.swift:142-177`) sets that state and the alert: Send repeats the send with `split=on` through the extension's `apiSendMessages` (`SimpleX SE/ShareAPI.swift:57-84`), and Cancel returns to the share view with the shared content and the comment, `bottomBar = .sendButton`. After Send it waits for the first item, which has the file (`:157-168`).

## 5. Protocol and API

JSON, with the fields new in this plan:

```
x.msg.new      {"msgId": ..., "event": "x.msg.new", "params": {"content": {"type": "text", "text": "<part 1>\n!- ... (long message, upgrade the app)!"},
                 "parts": {"version": 0, "split": {"partsId": "<base64url>", "count": 3, "olderAppsLength": 41}}}}
x.msg.part     {"msgId": ..., "event": "x.msg.part", "params": {"partsId": "<base64url>", "part": 2, "text": "..."}}
               in history, a part lost at the relay: {"partsId": "<base64url>", "part": 3}, without "text"
x.msg.edit     {"msgId": ..., "event": "x.msg.edit", "params": {"msgId": "<item ID>", "version": 1,
                 "splices": [{"at": 120, "remove": 5, "insert": "fixed"}]}}
               in a signed group or channel, the head, each part and each edit are signed messages, each on its own
x.msg.update   as now, with "parts" for an edit of a text with a version
CIMeta         "msgParts": {"count": 5, "received": 3, "skipped": [{"part": 3, "at": 30210}], "editSkipped": false}
               "textFolded": {"chainAddress": false}, for a folded item, to an app that set the fold limits; absent otherwise
ChatItemVersion  "textFolded": {"chainAddress": false}, as CIMeta
/_fold 24 16 32 8 4                        APISetFoldSettings; CRCmdOk
/_get item #1 42                           APIGetChatItem; CRChatItem, whole
/_get item version #1 42 7                 APIGetChatItemVersion; CRChatItemVersion, whole
```

Compatibility:

```
older core, x.msg.new with parts       part 1 and the text for older apps, as now; the field is ignored (deriveJSON, Protocol.hs:995)
older core, x.msg.part, x.msg.edit     events of an unknown type: messageError (Subscriber.hs:617, 1142); not shown in the mobile
                                       and desktop apps; the terminal app prints "error: unsupported message: ..." for each (View.hs:586)
older admin, unsigned head             re-encoded without parts: new members see part 1 and the small line
older admin, signed head               original bytes: new members see part 1 with parts on their way until the author's next message,
                                       or until the author's core sends the pending parts when the members connect
older relay                            the owner's core refuses the post and its edits with parts (R9)
remote sessions                        minRemoteCtrlVersion and minRemoteHostVersion (Remote.hs:77-82) are set to the release with parts,
                                       as at version bumps (5706142f3): an older desktop decodes neither the new confirmations nor
                                       the new commands, and an older phone does not answer /_get item
bots and the plugin                    newChatItems with msgParts; chatItemUpdated per part; whole texts, as they set no fold limits
```

The docs of the API are regenerated: `bots/api/TYPES.md`, `COMMANDS.md`, the TypeScript types (`packages/simplex-chat-client/types/typescript/src/types.ts`) and the Python types, from `bots/src/API/Docs/Types.hs` (`:217`, `:300`, `:482`) and `Commands.hs`; `APISetSendMsgParts` is a documented command, for bots (R16); the commands of the fold are commands of the apps, not documented for bots, which get whole texts. By D50, the docs entries of `APISendMessages` (`bots/src/API/Docs/Commands.hs:97`) and `APIForwardChatItems` (`:394`) get `OnOffParam "split" "splitMessages" (Just False)`, and the error types `CEMsgPartsContact`, so that a bot with sending in parts on can send to a contact with an older app. The docs of `CIMeta.msgVerified` state that it applies to a long item's text when `msgParts` is absent or complete. The protocol docs: `docs/protocol/simplex-chat.md` and `simplex-chat.schema.json`, for `parts`, `x.msg.part` and `x.msg.edit`.

## 6. Database

Migration `M2026MMDD_msg_parts`, SQLite and Postgres, named with the date of its merge and ordered after `M20261113_item_priority`; registered in both `Migrations.hs` and `simplex-chat.cabal`.

```sql
-- up
ALTER TABLE chat_items ADD COLUMN msg_parts TEXT;               -- MsgPartsState JSON; NULL: one message, no version
ALTER TABLE chat_items ADD COLUMN msg_parts_id BLOB;            -- the PartsId of parts on their way; NULL when none is on its way
CREATE INDEX idx_chat_items_msg_parts_id ON chat_items(user_id, msg_parts_id) WHERE msg_parts_id IS NOT NULL;
CREATE TABLE chat_item_signed_msgs (                            -- the signed parts and edits of a long item, for history (D49)
  chat_item_signed_msg_id INTEGER PRIMARY KEY AUTOINCREMENT,    -- the order received
  chat_item_id INTEGER NOT NULL REFERENCES chat_items ON DELETE CASCADE,
  msg_body BLOB NOT NULL,                                       -- as chat_items.item_msg_body
  msg_chat_binding TEXT NOT NULL,                               -- as chat_items.item_chat_binding
  msg_signatures BLOB NOT NULL                                  -- as chat_items.item_signatures
);
CREATE INDEX idx_chat_item_signed_msgs_chat_item_id ON chat_item_signed_msgs(chat_item_id);

-- down
DROP INDEX idx_chat_item_signed_msgs_chat_item_id;
DROP TABLE chat_item_signed_msgs;
DROP INDEX idx_chat_items_msg_parts_id;
ALTER TABLE chat_items DROP COLUMN msg_parts_id;
ALTER TABLE chat_items DROP COLUMN msg_parts;
```

- Postgres: `msg_parts TEXT`, `msg_parts_id BYTEA`; in `chat_item_signed_msgs`, `BIGINT GENERATED ALWAYS AS IDENTITY` and `BYTEA`, as the other tables are written there.
- `chat_item_signed_msgs` keeps the signed parts and edits beyond the 30 days after which the rows of `messages` are deleted (`deleteOldMessages`, `Library/Commands.hs:6737-6740`), as `item_msg_body` keeps a head. `chat_schema.sql` and `chat_query_plans.txt` are regenerated by the schema and query plan tests.
- The lookups filter the index rows of the user, the items with parts on their way, by `contact_id`, or by `group_id` with `group_member_id` and the scope columns.
- The messages of parts and edits are linked to their item in `chat_item_messages`, as the messages of updates are (`insertChatItemMessage_`, `Store/Messages.hs:2639`), so that they are deleted with it and their delivery updates its status. `getPendingGroupMessages` (`:377`) reads `chat_msg_event` for `msgEventTag`.

## 7. Changes by module

Core:

```
Types.hs                   PartsId
Protocol.hs                TextVersion, MsgParts, TextSplit, XMsgPart, XMsgEdit, Splice; tags, parser (:1503), encoder (:1596);
                           properties of section 1.1, signableContent with XMsgPart_ and XMsgEdit_ (:1459); msgPartsVersion,
                           maxMsgParts
Messages/Parts.hs          new: sections 1.2 and 2.1
Messages.hs                CIMeta.msgParts, CIMsgParts, SkippedPart, TextFold, CIMeta.textFolded and ChatItemVersion.textFolded (Nothing in
                           mkCIMeta :555, dummyMeta :595, mkItemVersion :1429); SndMessage.msgEventTag; FoldSettings (1.7);
                           drawnText, itemFoldLimits, foldChatItem, foldItemVersion, foldAChatItem, foldAChat,
                           foldAChatItemUpdate (2.7)
Messages/Batch.hs          unchanged: MsgBatch keeps its SndMessage list
Markdown.hs                FoldLimits, foldMarkdown (1.7, 2.7, 4.8)
Controller.hs              sendMsgParts, foldSettings, APISetSendMsgParts, APISetFoldSettings, APIGetChatItem, APIGetChatItemVersion,
                           CRChatItem, CRChatItemVersion, FCPartsOnWay, FCPartsSkipped, CEMsgPartsRelays,
                           CEMsgPartsContact and splitMessages of APISendMessages and APIForwardChatItems;
                           foldChatResponse, foldChatEvent; allowRemoteCommand (:750) for APISetFoldSettings
Mobile.hs                  chatSendRemoteCmdRetry (:393-394) and chatRecvMsg (:396-402) fold with foldSettings (4.8)
src/Simplex/Chat.hs        sendMsgParts <- newTVarIO False, foldSettings <- newTVarIO Nothing (:216)
Remote.hs                  minRemoteCtrlVersion, minRemoteHostVersion: the release with parts
Store/Messages.hs          section 2.2; msg_parts in ChatItemModeRow and the row conversions; textFolded in toChatItemVersion (:3446);
                           chat_item_signed_msgs, cleared by updateChatItemSignedMsg (:2828)
Library/Internal.hs        section 2.3; batchMsgFlags in batchSendConnMessagesB (:2531) and sendGroupSignedMessages_ (:2858);
                           pending parts of forwarded members; sendHistory (:1421) with the signed parts and edits, section 4.5
Library/Commands.hs        section 2.5; APISetSendMsgParts (:674, parser :6922); APISetFoldSettings, APIGetChatItem and
                           APIGetChatItemVersion beside APIGetChatItemInfo (:756, parser :6951); APIUpdateChatItem (:824) for direct
                           and group items, local items unchanged; APIPlanForwardChatItems (:1080), section 4.7; the relay version
                           check in sendGroupContentMessages_ (:5134) and APIUpdateChatItem; for a contact whose app is older,
                           the split in sendContactContentMessages (:5063), decided before setupSndFileTransfers (:5077) and
                           before prepareForward copies files (:1230-1236), and the refusal of a long edit or live message
                           (D48, 3.3); the parsers of split=on (:6952, :6969) and the terminal's sends with it (D50)
Library/Subscriber.hs      section 2.4; dispatch of XMsgPart and XMsgEdit in direct processEvent (:596), group processEvent
                           (:1093) and processForwardedMsg (:4153); heads in newContentMessage (:1980), newGroupContentMessage
                           (:2282), messageUpdate (:2127), groupMessageUpdate (:2373); contentChanged for both events (:1147);
                           requireVerifiedEdit (:2439) also for parts with text; addChatItemSignedMsg for signed parts and edits
View.hs                    while parts are on their way, updates are not shown, as live updates (:875), and the head's text
                           ends with " (part 1 of 5)"; a lost part: skippedPartSign at its place (SkippedPart.at); a skipped edit:
                           " (edit skipped)"; CEMsgPartsContact (D50): "<n> messages for a contact with an older app: send with
                           split=on"
```

Apps:

```
Kotlin model               CIMsgParts, SkippedPart, TextFold, CIMeta.msgParts, textFolded, partsOnWay, partsLost, isFolded,
                           ChatItemVersion.textFolded, ChatItem.withWholeText, ForwardConfirmation.PartsOnWay/PartsSkipped,
                           ChatErrorType.MsgPartsRelays, MsgPartsContact (D50), Format.Modal.Message, CC.ApiSetSendMsgParts
                           ("/_send_parts"), CC.ApiSetFoldSettings, CC.ApiGetChatItem, CC.ApiGetChatItemVersion,
                           CR.ApiChatItem ("chatItem") and CR.ApiChatItemVersion ("chatItemVersion"), named as CR.ApiChatItemInfo
                           (:6914), as a class of CR named ChatItem would shadow the model's ChatItem inside CR
Kotlin TextItemView        dots when meta.isLive or meta.partsOnWay (:244, :279, :290, :310, :479): animated while meta.recent,
                           three light dots otherwise for parts (still = partsOnWay), none for a live message, as now; the
                           condition at :244 reads the layout (:225), and only its live part is extended; in a folded
                           item the dots follow "Read more"; withReadMore, MarkdownText's onReadMore,
                           showFullMessage (4.8)
Kotlin FramedItemView      itemText, itemShownText, the drawn item and foldedText, CIMarkdownText's foldedText; in
                           CIMarkdownText, the expand icon at the top right with its touch area (4.8)
Kotlin CIMetaView          a red ic_edit when meta.msgParts?.editSkipped, in place of the grey pencil, whether or not itemEdited
                           (:102-104); the warning icon beside the time when meta.partsLost, with its touch area and the alert
                           of D47 (4.8)
Kotlin ChatItemView        tap on an item with editSkipped: alert "Edit skipped" (as sigMissingInfo, :136-144); Share, Copy and
                           Edit of a folded item load it whole (:432-474)
Kotlin ComposeView         editPrevMessage (:1214-1220), the desktop's up arrow, loads the whole copy of a folded item; the signing
                           notice of a forward also reads meta.textFolded?.chainAddress (:150) (4.8); send returns
                           SendResult (D50), and the voice recording is copied and deleted after Sent or Failed (:628-658, :952-984, 4.9)
Kotlin ChatView            forward alerts for the new confirmations (:3766-3833), section 4.7; extendedItems, wholeItems, Read more,
                           keepTopOfRow (4.8)
Kotlin TextSelection       getSelectedCopiedText and SelectionHandler with wholeItems (4.8)
Kotlin ChatItemInfoView    folded versions with Read more; Copy and Share load them whole (4.8)
Kotlin NtfManager          the notification text cut to 1,000 characters (:48)
Kotlin SimpleXAPI          the alert of CEMsgPartsRelays beside "Message is too large!" of sending (:1284-1294) and of
                           apiUpdateChatItem (:1360-1374), for the refusal of R9 (texts: D38); the alert of D50 for a contact,
                           SendResult (4.9); apiSetFoldSettings, apiGetChatItem, apiGetChatItemVersion
Kotlin Core                /_fold at the start (Core.kt:154)
Kotlin DeveloperView       a SettingsPreferenceItem with ic_article, "Send long messages in parts" (D38), in "Developer options",
                           after "Show slow API calls" (:62); Core.kt:154 and each change of the toggle or of developer tools
                           send /_send_parts with developerTools && the toggle (mockup 1-11)
Kotlin resources           ic_open_in_full.svg; strings below
iOS                        the same in ChatTypes.swift, MsgContentView.swift (:15-25, :53-105, messageText), CIMetaView.swift
                           (:138-140), FramedItemView.swift (:147), ChatView.swift (:1566-1628 and 4.8), ChatItemInfoView.swift,
                           ComposeView.swift (the signing notice of a forward, :146),
                           Notifications.swift (:77), SimpleXAPI.swift (:587-601, :2393), the relay alert, also where an edit fails (ComposeView.swift:1694-1697),
                           the alert of D50 with SendResult, the kept compose state and voice recording (4.9), DeveloperView.swift (:56-70: a settingsRow with "doc.text"
                           after "Confirm database upgrades"); the effective value of the toggle is also kept in a group default,
                           which the share extension sends at its start (SimpleX SE/ShareModel.swift:198, beside /_files_encrypt),
                           with /_fold 24 16 32 8 4; both are new cases of SEChatCommand (SimpleX SE/ShareAPI.swift:118); the
                           alert of D50 in the extension, ShareView.swift (:70-81) and ShareModel.swift (:142-177), and
                           apiSendMessages with split (ShareAPI.swift:57-84)
strings                    "Edit skipped", "An edit of this message didn't arrive. Its text may be out of date.",
                           "%d message(s) are still being received. Forward the received text?",
                           "A part of %d message(s) was lost. Forward the received text?", "Forward now", "Wait",
                           "Long message not sent", "Relay %@ of this channel uses an older version.", "Send long messages in parts",
                           "Full screen", "Message part lost", "A part of this message didn't arrive. The text has a gap where
                           it was." (D47); "Send as %d messages?", "%@ uses an older app version." (D50)
```

Plugin and bot libraries:

```
plugin messages.ts:195     isLive: meta.itemLive or parts on their way; it is used by hub.ts (:612, :621) and by the receive and send
                           tools (messages.ts:374, 382, 426; tools.ts:1131, 1281, 1624)
plugin hub.ts:656          passLive passes a member's held live items, not those with parts on their way, which the core
                           updates when the member's next message marks their parts lost
plugin lost parts          the text of an item with meta.msgParts.skipped not empty ends with a line "(a part of this message was
                           lost)" (D47), added by one function of messages.ts: in toMessage (:200), for the receive tools; in
                           pass (hub.ts:632-640) and in the edit branch of onUpdate (:623-628), after refusesCommand, parseGoal
                           and parseCommand read the text, for every text they give on: goalCommand (:636), control.reply
                           (:639), prompt (:640), editGoal (:624) and the prompt of an edit (:627)
plugin main-group.ts       unchanged: its commands are one line of a few characters (main-group.ts:8-11, control.ts:824-829),
                           so a text over one message is not one of them and is answered as an unknown command, as now
simplex-chat-nodejs        bot.ts subscribeChatItems (:111-128): an item with parts on their way is held; chatItemUpdated passes it
                           when none is on its way; chatItemsDeleted drops it
simplex-chat-python        client.py _dispatch_event (:675-696): the same
```

## 8. Tests

Haskell, `tests/`; `MessagePartsTests.hs` is added to `other-modules` of the test suite in `simplex-chat.cabal` and its spec to `main` of `Test.hs`, and `Messages/Parts.hs` to the library modules (docs/contributing/TESTS.md:25):

```
MessagePartsTests.hs (new)   the laws of section 2.1, with QuickCheck generators of texts with 4-byte characters,
                             control characters, combining marks and long lines without spaces
ProtocolTests.hs             x.msg.part with and without text, x.msg.edit, parts in x.msg.new and x.msg.update: encoded and parsed;
                             out-of-bound values and parts of version 0 without a split rejected; the head of a 40 KB text: content.text ends with olderAppsText of part 1,
                             olderAppsLength its length, and the JSON of each message passes fits
MarkdownTests.hs             olderAppsText parsed by the current parser: closed code block, then Small;
                             the laws of foldMarkdown (2.7), and its vectors: 24 lines, Nothing; 25 lines, 16 and no "…"; one
                             line of 907 characters, cut at the last space before 16 × 32 with "…" after the word; a heading and a
                             list of 30 entries, entries 1 to 15; a code block of 30 lines of 100 characters, its fence line and
                             15 lines; a code block of 30 lines of 1,000 characters, its fence line and the first 2 lines, the
                             second cut with "…"; a table of 30 rows, the header, its delimiter row and 14 rows; two full SimpleX
                             links on lines of their own and 22 lines of text, Nothing; a cut inside a link within a line, before
                             the link and "…"; a line after the first that starts with a link at the cut, the cut after the line
                             before it and no "…"; a first line that starts with a link at the cut, the link kept whole; other
                             limits, 60 lines over 40 folded to 30; 80 characters a line; "see [docs](<an address of
                             10,000 characters>)", one line: "see …"; the text "[x](<an address of 5,000 characters>)": "…"
MessageBatching.hs           batchMsgFlags: a batch of parts only has no notification; a batch with a head keeps the call's flags
```

`tests/ChatTests/`, one test for each rule. Messages that are lost, and edits that a member misses, are sent by the test through the sender's or the relay's agent, as `Groups.hs:16294-16304` sends a crafted message; no parameter or hook exists for tests.

```
R1   Direct.hs      a 40 KB text with the toggle on: one item at the sender and the recipient, the whole text
R2   Direct.hs      the recipient's item after the head: received 1 of 3; after the parts: complete
R3   Direct.hs      one item and one "new message" output at the recipient; the flags: MessageBatching.hs
R4   Direct.hs      an edit of one word: one x.msg.edit; a 20 KB paste: x.msg.update with parts; two edits far apart: two splices
R5   Direct.hs      a reply to a 40 KB item: the quote is 1,000 characters
R6   Groups.hs      forwarding a long item: sent in parts; with the toggle off: refused
R7   Direct.hs      a text over 8 parts, and a long text with the toggle off: SELargeMsg; with the toggle off, a text within
                    the signature's room of the limit: sent as one message, as today; a 40 KB reply to a contact whose core
                    is at the previous version: 3 items at both sides, one message each, in order, the whole text, the
                    quote in the first; a forward of a 40 KB item to that contact: the same, the forward mark in the first;
                    an edit of an item there to 40 KB, and a live message of 40 KB: SELargeMsg; an image with a
                    40 KB caption without split=on: CEMsgPartsContact 3, no item, no file transfer and no file copied for
                    a forward, and with it: the items; the responses recorded for the apps by apiFixture
                    "parts/older-contact"
R8   ProtocolTests  the encoded head (above); Direct.hs: the sender's head in its messages table ends with the line
R9   ChatRelays.hs  two relays: a long post received whole; a relay at the previous version: CEMsgPartsRelays with its name,
                    for the post and for an edit by splices
R10  Groups.hs      a signed group: the head and each part signed; the item verified from the head, while parts are on
                    their way and with a lost part; an unsigned part with text for the signed head, sent through the agent:
                    not placed, the bad-signature item; a signed edit by splices: applied, the item verified
     ChatRelays.hs  a signed post with parts and a signed edit by splices: history for a new member sends the head, the
                    parts and the edit in their original bytes, and the new member's item is verified, with the edited text;
                    the same after the rows of messages are deleted by deleteOldMessages
     Groups.hs      a group without relays: the admin's own signed long item, then its edit by splices, in a new member's
                    history: whole and verified; an unsigned long item edited to add a payment address: the whole text is
                    sent, signed, and the recipient's item is verified; a signed live message of 3 parts updated 20 times:
                    at most 3 parts and 3 edits stored, the last update the whole text, and history within them
R11  Direct.hs      a live message grown over two parts
R12  plugin         sending unchanged: its existing tests of long answers in several messages
R13  (API)          recorded responses for the app tests, below
R14  apps           app tests below
R15  Groups.hs      "fold recorded for the apps", below: a received message of 30 lines, folded after /_fold 24 16 32 8 4,
                    and whole by /_get item; MarkdownTests: the vectors
R31  Groups.hs      the recording below: a received silent message (priority -1) of 12 lines folded to 4, a normal one of
                    12 lines whole; a silent message of 12 lines updated to normal: whole
R16  Direct.hs      /_send_parts on and off
R17  plugin, nodejs, python   unit tests: an item with parts on its way is passed on once complete, or once its parts are marked lost;
                              the plugin's prompt, card reply, goal and toMessage of an item with a lost part end with "(a part of this
                              message was lost)"
R18  Direct.hs      an image with a long caption: the file in the head only
R19  ChatRelays.hs  a relay with the toggle off forwards parts and sends them in history
R20  Groups.hs      forward plan of an item with parts on their way: FCPartsOnWay; with a lost part: FCPartsSkipped;
                    with a file not received as well: FCFilesNotAccepted
R21  Direct.hs      part 3 not sent: part 4 shows part 3 lost; part 3 sent later is not placed;
                    a message of the author after the head shows the rest lost
     Groups.hs      a group through an admin: a message on the members' own connection does not mark the parts lost;
                    the pending parts complete the item when the members connect;
                    a long message forwarded by the admin and fully removed by a moderator at the member: when the members
                    connect, the pending parts do not create it again, and it is not shown
     Groups.hs      a member's head with another member's partsId, sent through the agent: the other member's parts are placed
                    on that member's item only
     ChatRelays.hs  an unsigned post as the channel between another owner's head and parts: no part lost;
                    a signed post as the channel, then a later signed post of the same owner: the rest lost;
                    a support-scope message of the author: no part lost
     ChatRelays.hs  history for a new member: a complete item, an item with a lost part (lost there too), an item whose last part
                    is lost (lost there too), an item edited by splices, a signed item edited by splices (verified), and a head
                    that does not fit when re-encoded (complete: split again; with a lost part: not sent); two relays: one text
R22  (laws)         MessagePartsTests
R23  Direct.hs      an edit not sent: the next edit is skipped; an edit with the whole text clears it; ChatRelays.hs: Example 3 of part 1
R24  MarkdownTests  the vector of other limits (above); apps: the limits sent at the start, below (R30)
R26  Groups.hs      the recording below: a live message updated from 10 to 30 lines, folded after the update
R27  Direct.hs      a reply to a 40 KB item: the quote is 1,000 characters (R5); apps: the notification text, below
R29  Groups.hs      the recording below: /_get item info of an item edited from 30 to 40 lines: both versions folded;
                    /_get item version: each whole
R30  Groups.hs      the recording below: without /_fold, every response and event has whole texts (bots and the plugin);
                    /_get item and /_get item version are whole after /_fold; an update by a part: chatItem and
                    prevChatItem both folded; a folded message with a payment address on line 25: textFolded.chainAddress
                    true, and false for a folded message without one
     MobileTests.hs beside its calls of chatRecvMsg and chatRecvMsgWait (:185-186): /_fold through chatSendCmd, a long
                    message received, and its event read by chatRecvMsg is folded; the sender is a second controller,
                    a TestCC of ChatClient connected by an invitation over chatSendCmd, as testChatApi has one controller
                    (:171-188) and the mobile tests run with an SMP server (Test.hs:183-189)
     RemoteTests.hs a desktop with /_fold controlling a phone: chatSendRemoteCmdRetry of the desktop's controller with the
                    phone's host id, /_get chat of a long message, is folded; the same through the phone's own controller,
                    without /_fold, is whole
```

"fold recorded for the apps", in `tests/ChatTests/Groups.hs`, beside "live message recorded for the apps" (`:123`, `:1791-1822`): `apiFixture "fold/read-more"` records `/_fold 24 16 32 8 4`, `/_get chat`, `/_get chats`, `/_get item`, `/_get item info` and `/_get item version` of the items below, through `chatSendCmd` (`tests/ChatTests/Utils.hs:1017-1023`), which folds as the apps' calls do; `eventsFixture "fold/updates"` records the events of the same items, folded by `foldChatEvent` with the limits of the test, as `chatRecvMsg` folds them (`recordItemEvent`, `:1054-1057`, records the events before `chatRecvMsg`). The items: a received message of 30 lines; a received message of 30 lines with a payment address on line 25, below the fold, in a group that does not sign messages; a chat card whose text has 20 lines; a message with a code block of 30 lines of 100 characters; a live message updated from 10 to 30 lines; a message edited from 30 to 40 lines; a long message with parts on their way, and one with a lost part, sent through the agent; a silent message of 12 lines, and a normal one of 12 lines.

Apps, on these recordings and on the core's other recorded responses (`docs/CONTRIBUTING.md`, "Pull requests and CI"):

| Rule | Kotlin (`common/src/desktopTest`) | iOS (`SimpleX Unit Tests`, `SimpleX Snapshots`) |
|---|---|---|
| R15, R24 | `ReadMoreTest` with `runComposeUiTest`: `FramedItemView` of the recorded folded item with `ItemContext(readMore = {})`: line 16 and "…" or not as the core cut it, "Read more" drawn; the chat card drawn whole; the same in the terminal layout | `ReadMoreTests`: `withReadMore` of the recorded items; snapshots of the folded message, the cut inside a line and the terminal layout |
| R25 | a tap on "Read more" calls `readMore`; `ChatPositionTest`: after `keepTopOfRow` and the growth of the row, its top is where it was, for the newest row, for a row above it, and for the oldest loaded row; `ChatLayout` composed as `GroupChatLayoutPreview` does (`views/chat/ChatView.kt:4013-4022`) with the recorded items and the recorded whole item: Read more, another chat in the `chat` state and back, and the message is folded | `ChatPositionTests`: after the whole item is stored and `updateItemsKeepingTop`, the cell's top is where it was, for the newest cell when it is the first visible one, for a first visible cell with an older index, and for a cell above the first visible one; a snapshot of the extended message |
| R26 | the recorded live message drawn whole at 10 lines and folded after its update to 30 | `ReadMoreTests`: the same |
| R27 | `NtfManager` with a recording `displayNotification` gets 1,000 characters for the recorded whole message with the code block | `ReadMoreTests`: the body of `createMessageReceivedNtf` for it has 1,000 characters |
| R28 | `fullMessage` on the recorded items: the live message after its update, `Text` of the update; marked deleted after opening, `MarkedDeleted`; marked deleted at opening, `Text`; removed, `Closed`. With `runComposeUiTest`: the expand icon at the top right, above the text's first line; a tap 20 dp left of the icon's centre and 16 dp below it, over the text's first line, opens `FULL_MESSAGE`; the view draws the recorded whole item; `getSelectedCopiedText` of a folded item inside a selection ends at "…" | `ReadMoreTests`: `fullMessage`, the same four cases; a snapshot of `FullMessageView` with a hidden secret |
| R29 | `ChatItemInfoView` of the recorded item info: both versions folded with "Read more"; the recorded whole version drawn after it | the same, and a snapshot |
| R14, D39 | the recorded item with parts on their way: dots, animated and still; the item with a lost part: the warning icon beside the time, and the alert on a tap 20 dp left of its centre; editSkipped on an item never edited: the red pencil and its alert; a long signed item with parts on their way: the verified mark; the two forward alerts | the same, and snapshots |
| R7, D48 | on the recorded responses of "parts/older-contact": the alert with 3 and the contact's name in bold on `CEMsgPartsContact`; Send repeats the command with `split=on` and the 3 items are added; Cancel, and a dismissal of the alert, return `Cancelled` and keep the composed message in the compose box without an error alert; a voice message with a long caption: after Cancel the recording exists and plays, after a failed send it is removed, as today | the same, the name without bold: `.cancelled`, the compose state and the recording, plain and encrypted, stay; a snapshot of the alert |
| R30 | `ComposeState.signedForChainAddress` with `ForwardingItems` of the recorded folded message whose payment address is below the fold: true; of the recorded folded message without one: false; with a recording `apiGetChatItem`: Copy, Share and the menu's Edit of the recorded folded item get the recorded whole text; `editPrevMessage` puts the whole text into the compose state; `/_fold 24 16 32 8 4` is sent at the start (80 on desktop), also when the app's layout is the terminal one | `signedForChainAddress` of the same two forwards: true and false; the same for Copy, Share and Edit, and the start |

Two iOS cases have no automated test: a tap on the expand icon of a failed message opens only the full-screen view, and a tap on the warning icon of a lost part, beside the time, shows only the alert of D47. The routing of a touch between SwiftUI gestures needs a touch, which the unit-test target that CI runs cannot deliver (`scripts/ci/README.md:101`); the plan routes them by the place of the targets (section 4.8), which holds no state to test. They are cases of the device test plan of the pull request, run by the Claude job of the ios-sim workflow when the owner asks for it (`scripts/ci/ios-sim/README.md:3`).

## 9. Order of work

```mermaid
flowchart LR
  PR["1. One pull request: core with parts and the fold, both apps with Read more, the plugin's receiving, the bot libraries, sending behind the developer toggle (D34); tests of section 8"] --> REL["Release: sending behind the toggle"]
  REL -.-> NEXT["2. One version later, a small pull request: sending on for everyone (D34): sendMsgParts True by default, the toggle removed"]
  NEXT -.-> PLUG["Plugin release: Claude's long answers as one message (R12)"]
```

The pull request is built in commits, each tested in CI with the tests of section 8 that it makes pass, with the haskell, kotlin and ios scopes as they apply, and a `ci-tests` block in its description with the names of the recording tests (`docs/CONTRIBUTING.md:93`):

1. The core's parts: sections 1.1 to 1.5, 2.1 to 2.5, and their tests.
2. The core's fold: sections 1.7, 2.7 and 4.8 for the core, the recording tests, and the laws of `foldMarkdown`.
3. The apps' fold and Read more: the item view, Read more with the top of the row kept, the whole items, the drag-selection copy, the expand icon and its tap target, the full-screen view, Copy, Share, Edit and item info, the notification text, `/_fold`, their tests and snapshots.
4. The apps' signs of a long message: the dots, the warning icon, the red pencil, the forward alerts, the developer toggle, the alerts of R7 and R9, their tests and snapshots.
5. The plugin's receiving and the bot libraries.

The second pull request is separate because it can be merged only one version after the first release.
