# Long texts as one message: specification

Part 3 of the plan, for the agents who implement and review it. Part 1: [1-people.md](1-people.md); decisions: [2-decisions.md](2-decisions.md); open questions: [questions.md](questions.md).

Paths: core `src/Simplex/Chat/` (`src/Simplex/Chat.hs` is named in full), Kotlin `apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/`, iOS `apps/ios/`, plugin `packages/simplex-chat-mcp/src/`. Lines are of commit c0a67e8c1, the base of this branch, except where master is named. Master has changed the apps since (#8483, 943c15535: the layout as a type), and the Read more plan, which ships first, changes them too, so the branch merges master before the app changes, and their lines are read again there.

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
    olderAppsLength :: Int,                 -- characters at the end of content.text that new cores remove
    digest :: Maybe FD.FileDigest           -- SHA-512 of the whole text, in a signed head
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
    digest :: Maybe FD.FileDigest,          -- SHA-512 of the resulting text, in a signed edit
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
signableContent       XMsgEdit_ True, XMsgPart_ False (:1459)
requiresSignature     False for both (default case)
```

`FD.FileDigest` is the digest type of the owner-signed roster (`:397`), SHA-512 over the UTF-8 bytes of the text; a text digest is the same concept.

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
    parts :: NonEmpty TextPart,             -- parts 1 .. k in order
    digest :: Maybe FD.FileDigest           -- from a signed head
  }

-- A span of the item text, in characters.
data TextPart
  = TPReceived {chars :: Int}               -- the text of a part, as received
  | TPSkipped {chars :: Int}                -- the sign of a lost part, with the line breaks added around it

-- A text and its state: the unit of the functions of section 2.1.
data LongText = LongText {text :: Text, state :: MsgPartsState}

data EditOutcome
  = EOApplied LongText                      -- the next version, applied
  | EOSkipped LongText                      -- a later version, or a text that is not complete: marked as skipped
  | EOVerified                              -- the current version, whose signed digest the complete text has
  | EOBadEdit                               -- the next version, whose splices do not give its signed digest
  | EOBadText                               -- the current version, whose signed digest the complete text does not have
  | EOIgnored                               -- an older version, or the current version unsigned or with the text not complete

-- The messages of a long item in history: the head's split, part 1, and parts 2 .. k with their numbers; Nothing: lost.
data HistoryParts = HistoryParts {split :: TextSplit, part1 :: Text, parts :: [(Int, Maybe Text)]}

-- The route of a message, against the head of the item it concerns (section 3.2).
data MsgRoute = SameRoute | OtherRoute
```

The invariants, kept by the functions of section 2.1:

```
1 <= length parts <= count <= maxMsgParts; 2 <= count
the first span is TPReceived; every span has chars > 0
partsVersion <= version
partsVersion < version  =>  length parts == count and no TPSkipped      -- edits apply only to complete texts
partsVersion == version  =>  text == the concatenation of the spans
parts on their way:  partsVersion == version and length parts < count
lost parts:          some TPSkipped
complete:            split == Nothing, or length parts == count and no TPSkipped
```

The sign of a lost part, in the item text and its formatted text, `Markdown.hs:54`:

```haskell
data Format = ... | PartSkipped {part :: Int}     -- its text is skippedPartSign part
```

`MCText`, `MCLink` and the other content kinds hold the whole received text in `text`, with the signs of lost parts and without the text for older apps (part 1, section 8).

### 1.3. Items and sent messages, `Messages.hs` and `Library/Internal.hs`

```haskell
-- Messages.hs: the view of the state in the API, a new field of CIMeta (:525)
data CIMeta c d = CIMeta {..., msgParts :: Maybe CIMsgParts}

data CIMsgParts = CIMsgParts
  { count :: Int,                           -- 1 when the last text received whole came in one message
    received :: Int,
    skipped :: [Int],
    editSkipped :: Bool
  }

-- Messages.hs:1225
data SndMessage = SndMessage {..., msgEventTag :: ACMEventTag}           -- a batch of x.msg.part only is sent without notification

-- Library/Internal.hs:3056
data NewSndChatItemData c = NewSndChatItemData {..., partMsgIds :: [MessageId], msgPartsState :: Maybe MsgPartsState}
```

`CIMeta.msgVerified` keeps its meaning, the signature of the message stored with the item; for a long item it applies to the text only when `msgParts` is absent or `received == count` (section 4.6).

### 1.4. Controller, `Controller.hs`

```haskell
data ChatController = ChatController {..., sendMsgParts :: TVar Bool}    -- beside encryptLocalFiles (:352); False

data ChatCommand = ... | APISetSendMsgParts Bool                         -- "/_send_parts on|off"

data ForwardConfirmation                                                 -- :1285
  = ...
  | FCPartsOnWay {itemsCount :: Int}
  | FCPartsSkipped {itemsCount :: Int}

data ChatErrorType = ... | CEMsgPartsRelays {relays :: [ContactName]}    -- channel relays below msgPartsVersion
```

### 1.5. Sending, `Library/Internal.hs`

```haskell
data PartsSending = PartsSending
  { partsOn :: Bool,                        -- sendMsgParts; True for history
    signed :: Bool,                         -- the head or edit is signed: it states the digest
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

`signed` is the Bool that the caller passes as `sign` to the group send function: for `x.msg.new`, `x.msg.update` and `x.msg.edit`, `groupMsgSigning sign` (`Library/Internal.hs:2417-2428`) signs exactly when it is True, as `requiresSignature` is False for them and `badgePresented` concerns profile events only. It is `signMsgs` (`Library/Commands.hs:5140`) for a new item, `reuseSign || hasChainAddress` (`:876-878`) for an edit, and False in direct chats and in history.

### 1.6. Apps

```kotlin
// Kotlin, model/ChatModel.kt
data class CIMeta(..., val msgParts: CIMsgParts? = null) {               // :4183
  val partsOnWay: Boolean get() = msgParts?.let { it.received + it.skipped.size < it.count } == true
  val partsComplete: Boolean get() = msgParts?.let { it.received == it.count } != false
}
@Serializable data class CIMsgParts(val count: Int, val received: Int, val skipped: List<Int>, val editSkipped: Boolean)
@Serializable @SerialName("partSkipped") class PartSkipped(val part: Int): Format()     // :5481
@Serializable @SerialName("partsOnWay") data class PartsOnWay(val itemsCount: Int) : ForwardConfirmation()       // :2762
@Serializable @SerialName("partsSkipped") data class PartsSkipped(val itemsCount: Int) : ForwardConfirmation()
@Serializable @SerialName("msgPartsRelays") class MsgPartsRelays(val relays: List<String>): ChatErrorType()
```

```swift
// iOS, SimpleXChat/ChatTypes.swift, SimpleXChat/APITypes.swift and Shared/Model/AppAPITypes.swift
public struct CIMeta { ...; public var msgParts: CIMsgParts?; public var partsOnWay: Bool; public var partsComplete: Bool }   // :4541
public struct CIMsgParts: Decodable, Hashable { public var count: Int; public var received: Int; public var skipped: [Int]; public var editSkipped: Bool }
public enum Format { ...; case partSkipped(part: Int) }                    // :6088
enum ForwardConfirmation { ...; case partsOnWay(itemsCount: Int); case partsSkipped(itemsCount: Int) }   // AppAPITypes.swift:1687
public enum ChatErrorType { ...; case msgPartsRelays(relays: [String]) }
```

## 2. Signatures

### 2.1. `Messages/Parts.hs`, new: pure functions with laws

```haskell
-- sending
splitText :: (Int -> Text -> Bool) -> Text -> Maybe (NonEmpty Text)
olderAppsText :: Text -> Text
textSplices :: Text -> Text -> [Splice]
applySplices :: [Splice] -> Text -> Maybe Text
textDigest :: Text -> FD.FileDigest
sentText :: MsgParts -> NonEmpty Text -> LongText

-- receiving
newLongText :: MsgParts -> Text -> LongText
placePart :: PartsId -> Int -> Maybe Text -> LongText -> Maybe LongText
skipPartsOnWay :: LongText -> LongText
applyEdit :: MsgRoute -> TextVersion -> [Splice] -> Maybe FD.FileDigest -> LongText -> EditOutcome
msgRoute :: Maybe GroupMemberId -> Maybe GroupMemberId -> MsgRoute
replaceText :: MsgParts -> Text -> LongText -> Maybe LongText
headDigestMatches :: LongText -> Maybe Bool

-- views
partsOnWay :: MsgPartsState -> Maybe PartsId
msgPartsView :: MsgPartsState -> CIMsgParts
skippedPartSign :: Int -> Text               -- "[part 3 skipped]"
markSkippedParts :: MsgPartsState -> ParsedMarkdown -> ParsedMarkdown
historyParts :: LongText -> Maybe HistoryParts
```

- `splitText fits t` returns the parts of `t`, at most `maxMsgParts`, each of which fits its message: `fits k p` is True when part `k` with text `p` fits (section 4.1).
- `olderAppsText part1` is the text appended to part 1: a newline, a line that closes the code block when `part1` ends inside one (D35), and the line `!- ... (long message, upgrade the app)!` (D32).
- `textSplices old new` compares the lines of the two texts, line breaks included: common first and last lines are skipped; the remaining lines are matched by their longest common subsequence when neither side has more than 1,000 of them, otherwise they form one splice. Each run of changed lines is one splice, with the common prefix and suffix of its characters trimmed.
- `sentText` is the sender's text and state after sending; `partsOnWay` is the `partsId` of parts on their way, the value of the column `msg_parts_id`.
- `headDigestMatches` compares the whole text with the digest of its signed head: Nothing while parts are on their way, after a lost part, or without a digest.
- `placePart pid k Nothing` marks part `k` lost in its place, as a later part marks the parts before it: history sends a part lost at the relay this way.
- `applyEdit route`: `msgRoute` of the item's `forwardedByMember` and the message's (section 3.2); a direct chat has one route, `SameRoute`.
- `historyParts` is Nothing when the current text is not made of received parts: it came in one message or was edited by splices. Its parts are parts 2 .. k, the received ones with their text and the lost ones with Nothing; parts on their way are not in it.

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
markSkippedParts:   the concatenated texts of the segments are unchanged
                    each sign is one segment with format PartSkipped, whose text is exactly skippedPartSign p;
                    the line breaks added around it are in the segments before and after it
                    every block range covers the same text as before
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
```

- `setCIPartsState` writes `msg_parts` and `msg_parts_id` (`partsOnWay`) in one statement, so that the two columns agree, and sets `updated_at` and `CIMeta.updatedAt` to the time given, so that the apps animate the dots for 10 seconds after each part (`meta.recent`, Kotlin `model/ChatModel.kt:4205`, iOS `SimpleXChat/ChatTypes.swift:4563`). It returns the item with `CIMeta.msgParts = msgPartsView` and its formatted text marked by `markSkippedParts`, so that `CEvtChatItemUpdated` and `CEvtNewChatItems` contain both.
- The item queries (`:2750`, `:3169`, `:3282`) read `msg_parts` in `ChatItemModeRow` (`:2314`); `toDirectChatItem` (`:2339`) and `toGroupChatItem` (`:2402`) build `CIMeta.msgParts` and mark the formatted text after parsing it (`:2367`, `:2463`).
- `getGroupCIIdByPartsId` takes the part's sender, so that a member who states another member's `partsId` in a head of its own does not take that member's parts. It finds, among the items with parts on their way, the item with the `partsId` of the sender: for a member, the member's own item (`group_member_id`), and, when the member is an owner, also an item received as the channel (`group_member_id IS NULL`); for no member, a part forwarded as the channel, an item received as the channel. A part of a post made as the channel is forwarded as the channel, signed or not, as it is not signed (`Store/Delivery.hs:162`). The items of the channel are the posts of all owners, so a part of the channel is placed on the first item of the channel, by `chat_item_id`, with its `partsId`. Items marked deleted are not found (part 1, section 7).
- `getGroupCIIdsPartsOnWay` returns the author's items with parts on their way in one chat scope (`group_scope_tag`, `group_scope_group_member_id`): the author's own items, and the items received as the channel whose signed head the author signed (`item_signed_by_group_member_id`, written for items of the main scope, `Store/Messages.hs:626-631, 652-655`). A list, as one author can have one such item on each route (section 3.2). A post made as the channel without a signature has no known author, so D30 does not apply to it (R21).
- Item creation is unchanged: the state is written by `setCIPartsState` after the item is created, the only writer of `msg_parts`.

A sign inside a code block is a segment of that block. Both apps draw the segments of a code block with the style of their formats (Kotlin `views/chat/item/MarkdownBlocks.kt:134-137`, `views/chat/item/TextItemView.kt:339-350`; iOS `Shared/Views/Chat/ChatItem/MsgContentView.swift:600-603, 962-965`), so such a sign is drawn as other lost-part signs, red italic, in the code font (R14), without code specific to code blocks.

### 2.3. `Library/Internal.hs`

```haskell
-- new: the messages of a new text, the head first: one message as now, or the head and its parts
newTextEvents :: PartsSending -> TextVersion -> MsgContainer -> CM (NonEmpty (ChatMsgEvent 'Json), Maybe MsgPartsState)

-- new: the messages of an edit of a sent item: x.msg.update as now, x.msg.edit, or the head of the whole text and its parts
editTextEvents :: PartsSending -> Maybe LongText -> MsgEditFields -> CM (NonEmpty (ChatMsgEvent 'Json), Maybe MsgPartsState)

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
- `editTextEvents sending lt_ fields`: parts are on when `partsOn` or `lt_` is present (R19). Without `lt_`, a text that fits one message by today's check is `XMsgUpdate` as now. With `lt_`, `textSplices (text lt) (text of fields)` is sent as `x.msg.edit` with the next version when its message passes `fits` and its inserted text is shorter than the new text; otherwise the whole text with the next version, as in `newTextEvents`. A signed edit states `textDigest` of the new text.
- `groupByItem` takes one result for each event, in order; an item with fewer results than events gets the internal error that names this requirement, as the callers log a length mismatch now (`Library/Commands.hs:5082`).
- `batchMsgFlags flags msgs` is `flags` with `notification = False` when every message of the batch is `x.msg.part`. It is applied to each batch in `batchSendConnMessagesB` (`:2531`) and in `prepareMsgReqs` of `sendGroupSignedMessages_` (`:2856`), so that parts are sent without notification, also when they are sent as pending messages (`sendPendingGroupMessages`, `:2972-2977`).
- `sendGroupSignedMessages_` (`:2811`): for a member of `MSAForwarded`, the `x.msg.part` messages of the call are also stored as pending messages of that member, and not listed in `GroupSndResult.pending`, so that its status stays "forwarded" (section 4.3). Heads are not stored: a part creates no item, so a pending part never brings back an item that the member deleted or a moderator removed.
- `sendGroupMessageFlags` returns the result of each event. `APIUpdateChatItem` fails when the head of the edit fails, as an edit fails now; otherwise the item is updated, and the errors of parts are reported by `CEvtChatErrors`, as for a new item (section 4.1).

### 2.4. `Library/Subscriber.hs`

```haskell
-- new, beside messageFileDescription (:2021) and groupMessageFileDescription (:2030)
messagePart :: Contact -> PartsId -> Int -> Maybe Text -> RcvMessage -> CM ()
groupMessagePart :: GroupInfo -> Maybe GroupMember -> PartsId -> Int -> Maybe Text -> RcvMessage -> CM (Maybe DeliveryTaskContext)

-- new, beside messageUpdate (:2127) and groupMessageUpdate (:2373), with their parameters and version, splices and digest for content
messageEdit :: Contact -> SharedMsgId -> TextVersion -> [Splice] -> Maybe FD.FileDigest -> RcvMessage -> MsgMeta -> Maybe Int -> Maybe Bool -> MsgPriority -> CM ()
groupMessageEdit :: GroupInfo -> Maybe GroupMember -> SharedMsgId -> TextVersion -> [Splice] -> Maybe FD.FileDigest -> Map MemberName MsgMention -> Maybe MsgScope -> RcvMessage -> UTCTime -> Maybe Int -> Maybe Bool -> Maybe Bool -> MsgPriority -> Maybe Bool -> CM (Maybe DeliveryTaskContext)

-- new: D30, before every event of the author other than x.msg.part; the item of an edit is excluded, as applyEdit marks it
skipDirectPartsOnWay :: Contact -> Maybe SharedMsgId -> CM ()
skipGroupPartsOnWay :: GroupInfo -> GroupMember -> Maybe GroupChatScopeInfo -> Maybe SharedMsgId -> RcvMessage -> CM ()
```

A part without text marks its part lost, in a direct chat as in a group: its sender is the author, a relay or an admin, each of whom can also leave the part out.

`skipGroupPartsOnWay` takes a known author: it is called for the events that state their chat scope, `x.msg.new`, `x.msg.update`, `x.msg.edit`, `x.msg.del` and `x.msg.react`, when the author is known (R21).

### 2.5. `Library/Commands.hs`

Signatures are unchanged. `sendContactContentMessages` (`:5063`) and `sendGroupContentMessages_` (`:5134`) make each item's messages by `newTextEvents`, send the messages of all items in one call of `sendDirectContactMessages` or `sendGroupMessages`, and group the results by `groupByItem`. `APIUpdateChatItem` (`:824`) builds `MsgEditFields` where it builds `XMsgUpdate` now (`:839`, `:875`) and sends the events of `editTextEvents` in one call: `sendDirectContactMessages` for a contact, `sendGroupMessageFlags` with its flags for a group (`:877-878`). The update links the head's message with the item, as now, and each part's message by `insertChatItemMessage_` (`Store/Messages.hs:2639`), and writes the returned state by `setCIPartsState`.

### 2.6. Apps, plugin and bot libraries

```kotlin
// Kotlin, views/chat/item/TextItemView.kt, beside withReadMore of the Read more plan
fun withSkippedParts(fold: ShownText, text: ShownText): ShownText
private fun typingIndicator(recent: Boolean, typingIdx: Int, still: Boolean): AnnotatedString      // :108
```

```swift
// iOS, SimpleXChat/ChatTypes.swift, beside withReadMore of the Read more plan
public func withSkippedParts(_ fold: ShownText, _ text: ShownText) -> ShownText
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

## 3. State machines

### 3.1. A long text at the recipient

Schema, one item: `LongText` (section 1.2).

```mermaid
stateDiagram-v2
  [*] --> OnWay: head, count > 1
  [*] --> Complete: head, one message
  OnWay --> OnWay: part next
  OnWay --> Complete: part count
  OnWay --> [*]: part count, a signed text without its digest: the bad-signature item (4.6)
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

Lost and parts on their way can hold together (part 3 lost, part 5 on its way): both signs are shown (D29). `EditSkipped` holds with a text that is complete at an earlier version: an edit of the next version is applied to it, and the mark stays, as a later version was already lost (part 1, Example 3).

Pseudocode of `Messages/Parts.hs`; `next = length parts + 1`:

```
newLongText MsgParts {version, split} t:
  split Nothing      -> LongText t (MsgPartsState version Nothing False)
  split (Just s)     -> LongText (T.dropEnd (olderAppsLength s) t)
                          (MsgPartsState version (Just (ReceivedSplit version (partsId s) (count s) [TPReceived (length of the text)] (digest s))) False)

placePart pid k t_ lt:
  Nothing unless pid == partsId, partsVersion == version and next <= k <= count
  t_ Nothing  -> lostTo k lt                          -- lost at the relay that sends history
  t_ (Just t) ->
    lt' = lostTo (k - 1) lt
    t' = a line break before t when lt' ends with a sign and t does not start with one; that break is added to the sign's span
    text' = text lt' <> t'; parts' = parts lt' ++ [TPReceived (length t)]

skipPartsOnWay lt = lostTo count lt          -- unchanged when no part is on its way

lostTo k lt: for each p in next .. k:
  s = a line break when the text does not end with one, then skippedPartSign p    -- the PartSkipped segment is skippedPartSign p only
  text += s; parts += TPSkipped (length s)

applyEdit route v splices d lt
  | v < version = EOIgnored
  | v == version = case d of
      Just d' | complete -> if textDigest text == d' then EOVerified else EOBadText
      _ -> EOIgnored
  | otherwise = let lt' = case route of SameRoute -> skipPartsOnWay lt; OtherRoute -> lt in
      if v == version + 1 && complete lt'
        then case applySplices splices (text lt') of
          Just t' | all (== textDigest t') d -> EOApplied lt' {text = t', version = v}
          Just _ -> EOBadEdit
          Nothing -> EOSkipped lt' {editSkipped = True}
        else EOSkipped lt' {editSkipped = True}

replaceText ps t lt
  | version ps <= version (state lt) = Nothing
  | otherwise = Just (newLongText ps t)       -- clears lost parts and editSkipped

headDigestMatches lt = (== textDigest text) <$> digest, when complete with received parts of the current version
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
  C -->|"yes"| S{"Splices fit one message and are shorter than the new text?"}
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
  N -->|"yes"| H["the head and parts 2..n: version 0 for a new item, 1 for an edit"]
```

An item without a parts state is at version 0, so its first edit with parts states version 1. In a channel, a new item with parts and an edit by `x.msg.edit` or with parts are refused with `CEMsgPartsRelays` while a relay is below `msgPartsVersion` (R9).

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

These are the checks of delivery: a batch of one element is the element itself (`Messages/Batch.hs:133`), and `compressToLimit` (`Library/Internal.hs:2557-2562`) compresses a body over the limit of a call with a post-quantum connection (`:2640`) by `compressedBatchMsgBody_` (`Protocol.hs:1124-1125`). `maxSignaturePrefix` is the length of the signature prefix of `encodeBatchElement` (`Messages/Batch.hs:46-49`) with one Ed25519 signature; every head and edit leaves room for it, signed or not, and history adds the prefix of a forwarded element within `maxForwardBatchLength` (`Protocol.hs:1002-1003`). Part 1 is measured with `olderAppsText` appended. Boundaries are part 1's (section 7): before the last line break that fits, after the last space, between characters, and never inside a character or before a combining mark; a part is never empty.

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
  R->>S: update; mentions of the whole text; the digest checked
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

- `groupMessagePart` returns `infoToDeliveryContext` of the item's scope, as `groupMessageFileDescription` does (`:2050`); a relay forwards a part when it is placed. `groupMessageEdit` returns the context whenever the item is found and the sender may edit it, so that relays forward each edit (R9), except `EOBadEdit`: an edit whose splices do not give its signed digest is not forwarded, as a message whose signature fails gets no delivery task today (`Library/Subscriber.hs:1068, 4186-4188`).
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
  alt splices fit one message and are shorter than the text
    I-->>C: x.msg.edit version + 1, digest when signed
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
               mentions of the new text; a signed edit stored by updateChatItemSignedMsg (:2828); setCIPartsState
EOSkipped lt   setCIPartsState: the red pencil
EOVerified     msg_signed verified; the signed edit stored by updateChatItemSignedMsg
EOBadEdit      today's bad-signature item (Library/Subscriber.hs:2445): "message rejected: bad signature"; the item is unchanged;
               relays do not forward the edit
EOBadText      the item is replaced by today's bad-signature item (section 4.6)
EOIgnored      nothing
```

An `x.msg.edit` for an item without a parts state is `EOSkipped` of a new state at version 0, as the item's text is not the text the splices were made from (an older admin forwarded its head without parts). `requireVerifiedEdit` (`Library/Subscriber.hs:2439-2446`) applies to `x.msg.edit` as to `x.msg.update`. An `x.msg.update` without `parts` for an item with a state is applied as now, and the state is removed.

### 4.5. History

`sendHistory` (`Library/Internal.hs:1421`) sends each long item as its messages, after the item's message today (`processContentItem`, `:1535-1567`):

```
an unsigned item:
  historyParts lt == Just h, and the re-encoded head fits (otherwise: below)
                              -> the head re-encoded with part1 h <> olderAppsText (part1 h) and parts {version, split h},
                                 and an x.msg.part for each part of h: its text, or Nothing for a lost part
  otherwise                   -> newTextEvents with partsOn and the item's version: a new PartsId
a signed item, its stored signed message (:1551-1555):
  the head of the current parts -> as now, and an x.msg.part for each part of historyParts
  an x.msg.edit                 -> the unsigned messages of the current text, as above, then the signed edit:
                                   the new member's core verifies the text by its digest (EOVerified)
  a message of one part         -> as now
mentions                         -> the item's mentions with their names as received: updatedMentionNames (:1543) is not applied
parts                            -> ChatMessage senderVRange Nothing, as file descriptions are sent (:1566)
```

- A part is placed only on the head of its sender and `partsId`, so the parts of two relays' new splits are never joined; the received parts are the same in every relay.
- A lost part is sent without text, so a new member shows it as lost in the same place, also after the last received part; parts still on their way at the relay are not sent, and the author's parts that the relay forwards later are placed on the same head, with the author's `partsId`.
- The re-encoded head fits when `encodeChatMessage maxEncodedMsgLength` encodes it (`Protocol.hs:1056`): it contains part 1 of the author's head, which left room for a signature, while the relay's quote, file invitation and version range can differ. When it does not fit and the item is complete, the item is split again by `newTextEvents`, whose `fits` measures the relay's own head, so `batchElements` (`:1432-1433`) never drops a head and keeps its parts. When it does not fit and the item has lost parts or parts on their way, the item is not sent in history, and is reported as an oversized history message is today (`:1432-1433`), as a new split would show the signs as text and the item as complete.

### 4.6. Signatures

- A signed head is stored as now: `msg_signed` verified (`Store/Messages.hs:578`), its signed bytes in `item_msg_body`. `setCIPartsState` and the updates by parts do not call `updateChatItemSignedMsg`, so the stored signed message stays the head's.
- The apps and the terminal app show the verified mark of a long item only when its text is complete: Kotlin `views/chat/item/CIMetaView.kt:134, 223` and iOS `Shared/Views/Chat/ChatItem/CIMetaView.swift:172` add `meta.partsComplete`, as `signedFileVerified` hides it for a file not verified (`views/chat/item/FramedItemView.kt:518`); `View.hs` shows ` (signed)` when `msgParts` is absent or complete. The red mark of a missing signature is shown as now.
- When no part is on its way and none is lost, `headDigestMatches` is checked. A text without the signed digest is shown as a message whose signature fails verification today: the item is deleted by `deleteGroupCIs` (`Library/Internal.hs:565-578`), which also cancels and deletes its file, as a full deletion does (`CEvtChatItemsDeleted`), and today's bad-signature item, "message rejected: bad signature" (`Messages/CIContent.hs:376`; Kotlin `strings.xml:1877`), is created with the head's time by `createInternalChatItem`, as for a message whose signature fails (`Library/Subscriber.hs:4187`). Clients that hold the item drop it on its deletion.
- Nothing of an incomplete item is shown as signed (R10): a payment address in it is shown with today's "not signed" note, as `messageSigned` also requires `partsComplete` in both apps (Kotlin `model/ChatModel.kt:3751-3755`, iOS `SimpleXChat/ChatTypes.swift:4235-4239`; the note: Kotlin `model/ChatModel.kt:5544-5547`).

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

The core returns one confirmation (`Library/Commands.hs:1087-1101`), so file issues come first and keep today's alerts and actions: Download for files not received (Kotlin `views/chat/ChatView.kt:3776`), and Forward, which forwards the received text of an item with parts as it is. The parts' alerts are shown when no file issue applies. The parts' alerts do not add the line "Forward messages without files?" (`:3759-3761`). A forwarded item is sent with its item text, signs of lost parts included, and is split as a new text (R6).

## 5. Protocol and API

JSON, with the fields new in this plan:

```
x.msg.new      {"msgId": ..., "event": "x.msg.new", "params": {"content": {"type": "text", "text": "<part 1>\n!- ... (long message, upgrade the app)!"},
                 "parts": {"version": 0, "split": {"partsId": "<base64url>", "count": 3, "olderAppsLength": 41, "digest": "<base64url>"}}}}
x.msg.part     {"msgId": ..., "event": "x.msg.part", "params": {"partsId": "<base64url>", "part": 2, "text": "..."}}
               in history, a part lost at the relay: {"partsId": "<base64url>", "part": 3}, without "text"
x.msg.edit     {"msgId": ..., "event": "x.msg.edit", "params": {"msgId": "<item ID>", "version": 1,
                 "splices": [{"at": 120, "remove": 5, "insert": "fixed"}], "digest": "<base64url>"}}
x.msg.update   as now, with "parts" for an edit of a text with a version
CIMeta         "msgParts": {"count": 3, "received": 2, "skipped": [], "editSkipped": false}
Format         {"type": "partSkipped", "part": 3}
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
                                       as at version bumps (5706142f3): an older desktop decodes neither partSkipped nor the new confirmations
bots and the plugin                    newChatItems with msgParts; chatItemUpdated per part
```

The docs of the API are regenerated: `bots/api/TYPES.md`, `COMMANDS.md`, the TypeScript types (`packages/simplex-chat-client/types/typescript/src/types.ts`) and the Python types, from `bots/src/API/Docs/Types.hs` (`:217`, `:300`, `:482`) and `Commands.hs`; `APISetSendMsgParts` is a documented command, for bots (R16). The docs of `CIMeta.msgVerified` state that it applies to a long item's text when `msgParts` is absent or complete. The protocol docs: `docs/protocol/simplex-chat.md` and `simplex-chat.schema.json`, for `parts`, `x.msg.part` and `x.msg.edit`.

## 6. Database

Migration `M2026MMDD_msg_parts`, SQLite and Postgres, named with the date of its merge and ordered after `M20261113_item_priority`; registered in both `Migrations.hs` and `simplex-chat.cabal`.

```sql
-- up
ALTER TABLE chat_items ADD COLUMN msg_parts TEXT;               -- MsgPartsState JSON; NULL: one message, no version
ALTER TABLE chat_items ADD COLUMN msg_parts_id BLOB;            -- the PartsId of parts on their way; NULL when none is on its way
CREATE INDEX idx_chat_items_msg_parts_id ON chat_items(user_id, msg_parts_id) WHERE msg_parts_id IS NOT NULL;

-- down
DROP INDEX idx_chat_items_msg_parts_id;
ALTER TABLE chat_items DROP COLUMN msg_parts_id;
ALTER TABLE chat_items DROP COLUMN msg_parts;
```

- Postgres: `msg_parts TEXT`, `msg_parts_id BYTEA`. `chat_schema.sql` and `chat_query_plans.txt` are regenerated by the schema and query plan tests.
- The lookups filter the index rows of the user, the items with parts on their way, by `contact_id`, or by `group_id` with `group_member_id` and the scope columns.
- The messages of parts and edits are linked to their item in `chat_item_messages`, as the messages of updates are (`insertChatItemMessage_`, `Store/Messages.hs:2639`), so that they are deleted with it and their delivery updates its status. `getPendingGroupMessages` (`:377`) reads `chat_msg_event` for `msgEventTag`.

## 7. Changes by module

Core:

```
Types.hs                   PartsId
Protocol.hs                TextVersion, MsgParts, TextSplit, XMsgPart, XMsgEdit, Splice; tags, parser (:1503), encoder (:1596);
                           properties of section 1.1; msgPartsVersion, maxMsgParts
Messages/Parts.hs          new: sections 1.2 and 2.1
Messages.hs                CIMeta.msgParts, CIMsgParts, mkCIMeta (:555); SndMessage.msgEventTag
Messages/Batch.hs          unchanged: MsgBatch keeps its SndMessage list
Markdown.hs                Format.PartSkipped; markdownText (:998) renders it as its sign
Controller.hs              sendMsgParts, APISetSendMsgParts, FCPartsOnWay, FCPartsSkipped, CEMsgPartsRelays
src/Simplex/Chat.hs        sendMsgParts <- newTVarIO False (:216)
Remote.hs                  minRemoteCtrlVersion, minRemoteHostVersion: the release with parts
Store/Messages.hs          section 2.2; msg_parts in ChatItemModeRow and the row conversions
Library/Internal.hs        section 2.3; batchMsgFlags in batchSendConnMessagesB (:2531) and sendGroupSignedMessages_ (:2858);
                           pending parts of forwarded members; sendHistory (:1421), section 4.5
Library/Commands.hs        section 2.5; APISetSendMsgParts (:674, parser :6922); APIUpdateChatItem (:824) for direct and group
                           items, local items unchanged; APIPlanForwardChatItems (:1080), section 4.7; the relay version check
                           in sendGroupContentMessages_ (:5134) and APIUpdateChatItem
Library/Subscriber.hs      section 2.4; dispatch of XMsgPart and XMsgEdit in direct processEvent (:596), group processEvent
                           (:1093) and processForwardedMsg (:4153); heads in newContentMessage (:1980), newGroupContentMessage
                           (:2282), messageUpdate (:2127), groupMessageUpdate (:2373); contentChanged for both events (:1147)
View.hs                    while parts are on their way, updates are not shown, as live updates (:875), and the head's text
                           ends with " (part 1 of 5)"; a lost part: its sign as text; a skipped edit: " (edit skipped)";
                           " (signed)" for a complete text (section 4.6)
```

Apps:

```
Kotlin model               CIMsgParts, CIMeta.msgParts, partsOnWay, partsComplete, Format.PartSkipped (style: Color.Red, italic,
                           as IntegrityErrorItemView.kt:57), ForwardConfirmation.PartsOnWay/PartsSkipped,
                           ChatErrorType.MsgPartsRelays, CC.ApiSetSendMsgParts ("/_send_parts");
                           messageSigned (:3751-3755) also requires meta.partsComplete (section 4.6)
Kotlin TextItemView        the when of formats (:344-475) and segmentDisplayText (:117-140): PartSkipped drawn as "part 3 skipped";
                           dots when meta.isLive or meta.partsOnWay (:244, :290, :310, :479): animated while meta.recent,
                           three light dots otherwise for parts (still = partsOnWay), none for a live message, as now. The
                           condition at :244 depends on the layout: on master since #8483 (943c15535) it reads the layout type,
                           layout == ChatLayoutMode.Terminal (:225, :244), and only its live part is extended
Kotlin Read more           FramedItemView: fold = foldedText(...)?.let { withSkippedParts(withReadMore(it, readMore), itemShownText(ci)) };
                           withSkippedParts appends, after "Read more", a line break and each PartSkipped segment of the text that
                           the fold cuts off; the dots follow the last segment. showFullMessage passes meta = item.meta and
                           showTimestamp = false to MarkdownText, so the dots follow the text there; the room it reserves for the
                           meta is invisible (reserveTimestampStyle, :55, :313), as in the chat; the signs are in the text. The place of the time when a sign
                           follows "Read more": Q29. With option A, the time follows the last segment, as the meta reserve
                           is appended to the last line now (:221, :228), so withSkippedParts is the only change.
Kotlin CIMetaView          a red ic_edit when meta.msgParts?.editSkipped, in place of the grey pencil, whether or not itemEdited (:101-103);
                           the verified mark only when meta.partsComplete (:134, :223)
Kotlin ChatItemView        tap on an item with editSkipped: alert "Edit skipped" (as sigMissingInfo, :136-144)
Kotlin ChatView            forward alerts for the new confirmations (:3743-3810), section 4.7
Kotlin SimpleXAPI          the alert of CEMsgPartsRelays beside "Message is too large!" of sending (:1284-1294) and of
                           apiUpdateChatItem (:1360-1374), for the edits that R9 refuses; the text: Q26
Kotlin DeveloperView       a SettingsPreferenceItem with ic_article (label: Q26) in "Developer options", after "Show slow API calls"
                           (:62); Core.kt:154 and each change of the toggle or of developer tools send /_send_parts with
                           developerTools && the toggle (mockup 1-11)
iOS                        the same in ChatTypes.swift, MsgContentView.swift (:15-25, :53-105, messageText), CIMetaView.swift
                           (:138-140, :172), FramedItemView.swift (:147), ChatView.swift (:1571-1633), SimpleXAPI.swift (:587-601, :2393),
                           the relay alert also where an edit fails (ComposeView.swift:1694-1697), messageSigned (ChatTypes.swift:4235-4239),
                           DeveloperView.swift (:56-70: a settingsRow with "doc.text" after "Confirm database upgrades");
                           the effective value is also kept in a group default,
                           which the share extension sends at its start (SimpleX SE/ShareModel.swift:198, beside /_files_encrypt)
strings                    "Edit skipped", "An edit of this message didn't arrive. Its text may be out of date.",
                           "part %d skipped", "%d message(s) are still being received. Forward the received text?",
                           "A part of %d message(s) was lost. Forward the received text?", "Forward now", "Wait";
                           the relay alert and the toggle label: Q26
```

The Read more plan (`plans/2026-12-07-read-more/` on `ep/read-more`) ships first; this plan adds the marks to its folded text and full-screen view.

Plugin and bot libraries:

```
plugin messages.ts:195     isLive: meta.itemLive or parts on their way; it is used by hub.ts (:498, :507) and by the receive and send
                           tools (messages.ts:374, 382, 426; tools.ts:1089, 1239, 1582)
plugin hub.ts:538          passLive passes a member's held live items, not those with parts on their way, which the core
                           updates when the member's next message marks their parts lost
plugin main-group.ts       unchanged: its commands are one line of a few characters (main-group.ts:8-11, control.ts:814-819),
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
MarkdownTests.hs             olderAppsText parsed by the current parser: closed code block, then Small
MessageBatching.hs           batchMsgFlags: a batch of parts only has no notification; a batch with a head keeps the call's flags
```

`tests/ChatTests/`, one test for each rule. Messages that are lost, and edits that a member misses, are sent by the test through the sender's or the relay's agent, as `Groups.hs:16264-16274` sends a crafted message; no parameter or hook exists for tests.

```
R1   Direct.hs      a 40 KB text with the toggle on: one item at the sender and the recipient, the whole text
R2   Direct.hs      the recipient's item after the head: received 1 of 3; after the parts: complete
R3   Direct.hs      one item and one "new message" output at the recipient; the flags: MessageBatching.hs
R4   Direct.hs      an edit of one word: one x.msg.edit; a 20 KB paste: x.msg.update with parts; two edits far apart: two splices
R5   Direct.hs      a reply to a 40 KB item: the quote is 1,000 characters
R6   Groups.hs      forwarding a long item: sent in parts; with the toggle off: refused
R7   Direct.hs      a text over 8 parts, and a long text with the toggle off: SELargeMsg; with the toggle off, a text within
                    the signature's room of the limit: sent as one message, as today
R8   ProtocolTests  the encoded head (above); Direct.hs: the sender's head in its messages table ends with the line
R9   ChatRelays.hs  two relays: a long post received whole; a relay at the previous version: CEMsgPartsRelays with its name,
                    for the post and for an edit by splices
R10  Groups.hs      a signed group: the item verified when complete; with a lost part: not verified; parts with another text than
                    the signed digest, sent through the agent: the item and its file replaced by "message rejected: bad signature";
                    a signed edit whose splices do not give its digest: the bad-signature item, and the relay does not forward it
R11  Direct.hs      a live message grown over two parts
R12  plugin         sending unchanged: its existing tests of long answers in several messages
R13  (API)          recorded responses for the app tests, below
R14  apps           app tests below
R15                 the Read more plan, and the marks after "Read more": app tests below
R16  Direct.hs      /_send_parts on and off
R17  plugin, nodejs, python   unit tests: an item with parts on its way is passed on once complete, or once its parts are marked lost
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
```

Apps, on the core's recorded responses (`docs/CONTRIBUTING.md`, "Pull requests and CI"): an item with parts on their way (dots, animated and still), with a lost part (red line, folded and in place, in the full-screen view), with editSkipped on an item never edited (red pencil and alert), a long signed item not complete (no verified mark), and the two forward alerts; snapshot tests in both apps.

## 9. Order of work

```mermaid
flowchart LR
  PR["1. One pull request: core, both apps, the plugin's receiving, the bot libraries, sending behind the developer toggle (D34); tests of section 8"] --> REL["Release: sending behind the toggle"]
  REL -.-> NEXT["2. One version later, a small pull request: sending on for everyone (D34): sendMsgParts True by default, the toggle removed"]
  NEXT -.-> PLUG["Plugin release: Claude's long answers as one message (R12)"]
```

The pull request is built in commits by module, each tested in CI with the tests of section 8; master, with the Read more plan, is merged before the app commits. The second pull request is separate because it can be merged only one version after the first release.
