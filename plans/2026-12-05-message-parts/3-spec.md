# Long texts as one message: specification

Part 3 of the plan, for the agents who implement and review it. Part 1: [1-people.md](1-people.md); decisions: [2-decisions.md](2-decisions.md); open questions: [questions.md](questions.md).

Paths: core `src/Simplex/Chat/`, Kotlin `apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/`, iOS `apps/ios/`, plugin `packages/simplex-chat-mcp/src/`. Lines are of commit c0a67e8c1, the base of this branch.

## 1. Types

Types and signatures are confirmed by the owner before any body is written (sections 1 and 2).

### 1.1. Protocol, `Protocol.hs`

```haskell
-- 24 - long texts in parts, edits as splices
msgPartsVersion :: VersionChat
msgPartsVersion = VersionChat 24            -- currentChatVersion (:99) becomes 24

maxMsgParts :: Int
maxMsgParts = 8

-- The parts of a text sent in more than one message, or the version of a text that had more than one part.
data MsgParts = MsgParts
  { count :: Int,                           -- 1 .. maxMsgParts; 1 only in an edit with the whole text
    version :: Int,                         -- 0 for a new text
    olderAppsText :: Int,                   -- characters at the end of content.text that new cores remove
    digest :: Maybe FD.FileDigest           -- SHA-512 of the whole text, in a signed head of more than one part
  }

data MsgContainer = MsgContainer {..., parts :: Maybe MsgParts}          -- :759, last field; absent: one part
XMsgUpdate :: {..., parts :: Maybe MsgParts} -> ChatMsgEvent 'Json       -- :487, last field

-- x.msg.part: part k of a version of the text of item msgId, 2 <= k <= count, sent after its head.
XMsgPart :: {msgId :: SharedMsgId, version :: Int, part :: Int, text :: Text} -> ChatMsgEvent 'Json

-- x.msg.edit: version `version` of the text of item msgId, made by the splices from version - 1.
XMsgEdit ::
  { msgId :: SharedMsgId,
    version :: Int,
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

Parsing states the bounds, so that the handlers check nothing that the type states:

```
MsgParts      1 <= count <= maxMsgParts
              version >= 0
              olderAppsText >= 0; absent: 0
XMsgPart      2 <= part <= maxMsgParts
              version >= 0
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

`FD.FileDigest` is the digest type of the owner-signed roster (`:397`), SHA-512 over the UTF-8 bytes of the text.

### 1.2. Items, `Messages.hs` and `Messages/Parts.hs`

The state of a long text, stored with its item as JSON in `chat_items.msg_parts`:

```haskell
data MsgPartsState = MsgPartsState
  { count :: Int,                           -- parts of the current version
    version :: Int,
    received :: Int,                        -- parts placed; part 1 is always placed
    skipped :: [SkippedPart],               -- lost parts, ascending
    editSkipped :: Bool,                    -- an edit of a later version was not applied
    digest :: Maybe FD.FileDigest,          -- of the current version, until the text is verified
    mentions :: Map MemberName MsgMention   -- of the current version, while parts are on their way
  }

data SkippedPart = SkippedPart
  { part :: Int,
    at :: Int                               -- character offset of its sign in the item text
  }
```

Its view in the API, a new field of `CIMeta` (`:525`):

```haskell
data CIMeta c d = CIMeta {..., msgParts :: Maybe CIMsgParts}

data CIMsgParts = CIMsgParts
  { count :: Int,
    received :: Int,
    skipped :: [Int],
    editSkipped :: Bool
  }
```

The invariants of `MsgPartsState`, kept by the functions of `Messages/Parts.hs`, the only module that changes it:

```
1 <= received <= count <= maxMsgParts
received + length skipped <= count
the parts of skipped are distinct, in 2 .. count, ascending
parts on their way:  received + length skipped < count
complete:            received == count
mentions:            empty unless parts are on their way
```

A received long text, the unit of the receiving functions:

```haskell
data LongText = LongText {text :: Text, parts :: MsgPartsState}
```

The sign of a lost part, in the item text and its formatted text, `Markdown.hs:54`:

```haskell
data Format = ... | PartSkipped {part :: Int}     -- its text is skippedPartSign part
```

`MCText`, `MCLink` and the other content kinds hold the whole received text in `text`, with the signs of lost parts and without the text for older apps (part 1, section 8).

### 1.3. Sent messages, `Messages.hs:1225`

```haskell
data SndMessage = SndMessage
  { msgId :: MessageId,
    sharedMsgId :: SharedMsgId,
    msgBody :: MsgBody,
    signedMsg_ :: Maybe SignedMsg,
    msgEventTag :: ACMEventTag              -- new: a batch of x.msg.part only is sent without notification
  }
```

### 1.4. Controller, `Controller.hs`

```haskell
data ChatController = ChatController {..., sendMsgParts :: TVar Bool}    -- beside encryptLocalFiles (:352); False

data ChatCommand = ... | APISetSendMsgParts Bool                         -- "/_send_parts on|off"

data ForwardConfirmation                                                 -- :1285
  = ...
  | FCPartsOnWay {itemsCount :: Int}
  | FCPartsSkipped {itemsCount :: Int}

data ChatErrorType = ... | CEMsgPartsRelays {relays :: [ContactName]}    -- channel relays below msgPartsVersion (Q26)
```

### 1.5. Apps

```kotlin
// Kotlin, model/ChatModel.kt
data class CIMeta(..., val msgParts: CIMsgParts? = null)                   // :4183
@Serializable data class CIMsgParts(val count: Int, val received: Int, val skipped: List<Int>, val editSkipped: Boolean)
@Serializable @SerialName("partSkipped") class PartSkipped(val part: Int): Format()     // :5481
@Serializable @SerialName("partsOnWay") data class PartsOnWay(val itemsCount: Int) : ForwardConfirmation()       // :2762
@Serializable @SerialName("partsSkipped") data class PartsSkipped(val itemsCount: Int) : ForwardConfirmation()
```

```swift
// iOS, SimpleXChat/ChatTypes.swift and Shared/Model/AppAPITypes.swift
public struct CIMeta { ...; public var msgParts: CIMsgParts? }           // :4541
public struct CIMsgParts: Decodable, Hashable { public var count: Int; public var received: Int; public var skipped: [Int]; public var editSkipped: Bool }
public enum Format { ...; case partSkipped(part: Int) }                    // :6088
enum ForwardConfirmation { ...; case partsOnWay(itemsCount: Int); case partsSkipped(itemsCount: Int) }   // AppAPITypes.swift:1687
```

## 2. Signatures

### 2.1. `Messages/Parts.hs`, new: pure functions with laws

```haskell
-- sending
splitText :: (Int -> Text -> Bool) -> Text -> Maybe (NonEmpty Text)
olderAppsText :: Text -> Text
textSplices :: Text -> Text -> [Splice]
textDigest :: Text -> FD.FileDigest

-- receiving
newLongText :: MsgParts -> Text -> Map MemberName MsgMention -> LongText
placePart :: Int -> Int -> Text -> LongText -> Maybe LongText
skipPartsOnWay :: LongText -> LongText
applyEdit :: Int -> [Splice] -> Maybe FD.FileDigest -> LongText -> EditOutcome
replaceText :: MsgParts -> Text -> Map MemberName MsgMention -> LongText -> Maybe LongText
applySplices :: [Splice] -> Text -> Maybe Text

data EditOutcome
  = EOApplied LongText                      -- the next version, applied
  | EOSkipped LongText                      -- a later version, or a text with lost parts: marked
  | EOCurrent                               -- the current version, as in history: its digest is checked
  | EOOlder                                 -- ignored

-- views
msgPartsView :: MsgPartsState -> CIMsgParts
partsOnWay :: MsgPartsState -> Bool
skippedPartSign :: Int -> Text               -- "[part 3 skipped]"
markSkippedParts :: [SkippedPart] -> ParsedMarkdown -> ParsedMarkdown
```

`splitText fits t` returns the parts of `t`, at most `maxMsgParts`, each of which fits its message: `fits k p` is True when part `k` with text `p` fits (section 4.1). `olderAppsText part1` is the text appended to part 1: a newline, a line that closes the code block when `part1` ends inside one (D35), and the line `!- ... (long message, upgrade the app)!` (D32).

Laws, checked by property tests in `tests/MessagePartsTests.hs`:

```
splitText:          splitText fits t == Just ps  =>  T.concat ps == t
                    splitText fits t == Just ps  =>  and (zipWith fits [1 ..] ps) && length ps <= maxMsgParts
                    each part is whole characters: T.unpack (T.concat ps) == T.unpack t
textSplices:        applySplices (textSplices a b) a == Just b
                    textSplices a a == []
applySplices:       applySplices [] t == Just t
                    applySplices (s1 <> s2) t == (applySplices s1 t >>= applySplices s2)
placePart:          placing parts 2 .. n in order after newLongText gives the whole text and received == n
                    placePart of a part k < next or of another version == Nothing
skipPartsOnWay:     idempotent; no parts on their way afterwards
markSkippedParts:   the concatenated texts of the segments are unchanged
                    each sign is one segment with format PartSkipped
                    every block range covers the same text as before
olderAppsText:      parsing part1 <> olderAppsText part1 with 7.1's parser ends outside a code block,
                    and its last segment has format Small
```

### 2.2. `Store/Messages.hs`

```haskell
-- changed: the parts state is created with the item
createNewChatItem_ :: ... -> Maybe MsgPartsState -> ... -> IO ChatItemId            -- :601
createNewSndChatItem :: ... -> Maybe MsgPartsState -> ... -> IO ChatItemId          -- :559
createNewRcvChatItem :: ... -> Maybe MsgPartsState -> ... -> IO (ChatItemId, Maybe (CIQuote c))   -- :575

-- new
getMsgPartsState :: DB.Connection -> ChatItemId -> IO (Maybe MsgPartsState)
setMsgPartsState :: DB.Connection -> ChatItemId -> Maybe MsgPartsState -> IO ()
getDirectCIPartsOnWay :: DB.Connection -> User -> Contact -> IO (Maybe (CChatItem 'CTDirect))
getGroupCIPartsOnWay :: DB.Connection -> User -> GroupInfo -> Maybe GroupMember -> IO (Maybe (CChatItem 'CTGroup))
```

`setMsgPartsState` writes `msg_parts` and `msg_parts_on_way` in one statement, so that the two columns agree. The item queries (`:2750`, `:3169`, `:3282`) read `msg_parts` in `ChatItemModeRow` (`:2314`); the row conversions build `CIMeta.msgParts` with `msgPartsView` and the formatted text with `markSkippedParts`.

A sign inside a code block is a segment of that block. Both apps draw the segments of a code block with the style of their formats (Kotlin `views/chat/item/MarkdownBlocks.kt:134-137`, `views/chat/item/TextItemView.kt:339-350`; iOS `Shared/Views/Chat/ChatItem/MsgContentView.swift:600-603, 962-965`), so such a sign is drawn as other lost-part signs, red italic, in the code font (R14), without code specific to code blocks.

### 2.3. `Library/Internal.hs`

```haskell
-- new: how the text of one item is sent
data PartsSending = PartsSending
  { partsOn :: Bool,                        -- the toggle, or an item that already has parts (R19)
    signed :: Bool,                         -- the head or edit is signed: it states the digest
    pqSupport :: PQSupport                  -- of the recipients' connections: compressed parts are measured
  }

-- new: the messages of one new item, the head first, and its parts state; one message when the text fits
newTextEvents :: PartsSending -> MsgContainer -> CM (NonEmpty (ChatMsgEvent 'Json), Maybe MsgPartsState)

-- new: the messages of an update of a sent item, from its parts state and old content and the XMsgUpdate with the new text
updateTextEvents :: PartsSending -> Maybe MsgPartsState -> MsgContent -> ChatMsgEvent 'Json -> CM (NonEmpty (ChatMsgEvent 'Json), Maybe MsgPartsState)

-- new: messages of several items in one call of the agent; an item fails whole
sendDirectContactItemMessages :: User -> Contact -> NonEmpty (NonEmpty (ChatMsgEvent 'Json)) -> CM [Either ChatError (NonEmpty SndMessage)]
sendGroupItemMessages :: User -> GroupInfoKeys -> Maybe GroupChatScope -> ShowGroupAsSender -> [GroupMember] -> Bool -> NonEmpty (NonEmpty (ChatMsgEvent 'Json)) -> CM (NonEmpty (Either ChatError (NonEmpty SndMessage)), GroupSndResult)

-- changed: each is the new function with one message per item
sendDirectContactMessages :: MsgEncodingI e => User -> Contact -> NonEmpty (ChatMsgEvent e) -> CM [Either ChatError SndMessage]      -- :2306
sendGroupMessages :: MsgEncodingI e => User -> GroupInfoKeys -> Maybe GroupChatScope -> ShowGroupAsSender -> [GroupMember] -> Bool -> NonEmpty (ChatMsgEvent e) -> CM (NonEmpty (Either ChatError SndMessage), GroupSndResult)   -- :2766

-- new: the flag of a batch
batchMsgFlags :: MsgFlags -> [SndMessage] -> MsgFlags

-- changed: a quoted text is cut to maxQuotedTextLength
quoteContent :: MsgContent -> MsgContent -> Maybe (CIFile d) -> MsgContent           -- :374
maxQuotedTextLength :: Int                                                           -- 1,000 characters

-- changed: the parts state of a sent and of a received item
data NewSndChatItemData c = NewSndChatItemData {..., msgPartsState :: Maybe MsgPartsState}   -- :3056
saveRcvChatItem' :: ... -> Maybe MsgPartsState -> CM (ChatItem c 'MDRcv, ChatInfo c)          -- :3112
```

`newTextEvents sending mc`: when `XMsgNew mc` fits one message, the result is that message and `Nothing`; otherwise, with `partsOn`, the head with version 0 and the parts; without `partsOn`, or over `maxMsgParts` parts, the error `ChatErrorStore SELargeMsg` (part 1, R7).

`updateTextEvents sending state_ oldMC event`: `event` is the `XMsgUpdate` that the command builds as now (`Library/Commands.hs:839`, `:875`); any other event is an internal error that names this requirement. The result follows section 3.3: the event as now; `XMsgEdit` with the next version; or the head of the whole text with the next version and its parts.

`signed` is `signMsgs` of `sendGroupContentMessages_` (`Library/Commands.hs:5140`) for a new item and the signing argument of the update (`:878`) for an edit; False in direct chats.

### 2.4. `Library/Subscriber.hs`

```haskell
-- new, beside messageFileDescription (:2021) and groupMessageFileDescription (:2030)
messagePart :: Contact -> SharedMsgId -> Int -> Int -> Text -> RcvMessage -> CM ()
groupMessagePart :: GroupInfo -> Maybe GroupMember -> SharedMsgId -> Int -> Int -> Text -> RcvMessage -> CM (Maybe DeliveryTaskContext)

-- new, beside messageUpdate (:2127) and groupMessageUpdate (:2373), with their parameters and version, splices and digest for content
messageEdit :: Contact -> SharedMsgId -> Int -> [Splice] -> Maybe FD.FileDigest -> RcvMessage -> MsgMeta -> Maybe Int -> Maybe Bool -> MsgPriority -> CM ()
groupMessageEdit :: GroupInfo -> Maybe GroupMember -> SharedMsgId -> Int -> [Splice] -> Maybe FD.FileDigest -> Map MemberName MsgMention -> Maybe MsgScope -> RcvMessage -> UTCTime -> Maybe Int -> Maybe Bool -> Maybe Bool -> MsgPriority -> Maybe Bool -> CM (Maybe DeliveryTaskContext)

-- new: D30, before every event of the author other than x.msg.part
skipDirectPartsOnWay :: Contact -> CM ()
skipGroupPartsOnWay :: GroupInfo -> Maybe GroupMember -> RcvMessage -> CM ()
```

### 2.5. `Library/Commands.hs`

```haskell
-- changed: an item's messages are made by newTextEvents and sent by the item functions
sendContactContentMessages :: User -> ContactId -> Bool -> Maybe Int -> NonEmpty ComposedMessageReq -> CM ChatResponse        -- :5063
sendGroupContentMessages_ :: ... -> CM ChatResponse                                                                            -- :5134
```

`APIUpdateChatItem` (`:824`) keeps building `XMsgUpdate` as now and passes it to `updateTextEvents`; the messages it returns are sent in one call, and the item is saved with the returned parts state.

## 3. State machines

### 3.1. A long text at the recipient

Schema, one item: `LongText` (section 1.2).

```mermaid
stateDiagram-v2
  [*] --> OnWay: head, count > 1
  [*] --> Complete: head, count = 1
  OnWay --> OnWay: part next
  OnWay --> Complete: part count
  OnWay --> Lost: part k > next
  OnWay --> Lost: message of the author, same route
  Lost --> Lost: part k > next
  Complete --> Complete: edit v + 1
  Complete --> EditSkipped: edit > v + 1
  OnWay --> EditSkipped: edit, same route
  Lost --> EditSkipped: edit
  EditSkipped --> EditSkipped: edit
  Lost --> OnWay: whole text, count > 1
  EditSkipped --> OnWay: whole text, count > 1
  Complete --> OnWay: whole text, count > 1
  OnWay --> Complete: whole text, count = 1
  Lost --> Complete: whole text, count = 1
  EditSkipped --> Complete: whole text, count = 1
```

Each state is read from the last row of `msg_parts`:

```
OnWay         received + length skipped < count, skipped == []
Lost          skipped /= []
Complete      received == count, not editSkipped
EditSkipped   editSkipped
```

Lost and parts on their way can hold together (part 3 lost, part 5 on its way): both signs are shown (D29).

Pseudocode of `Messages/Parts.hs`; `next = received + length skipped + 1`:

```
newLongText MsgParts {count, version, olderAppsText, digest} t mentions:
  text = T.dropEnd olderAppsText t
  MsgPartsState {count, version, received = 1, skipped = [], editSkipped = False, digest,
                 mentions = if count > 1 then mentions else M.empty}

placePart v k t lt:
  Nothing unless v == version and k >= next and k <= count
  lt' = lostTo (k - 1) lt
  text' = text lt' <> lineStart t                    -- a newline before t when the text ends with a sign
  received' = received + 1; mentions' = M.empty when no part is on its way

skipPartsOnWay lt = lostTo count lt

lostTo k lt: for each p in next .. k:
  at = length of text, after a newline when the text does not end with one
  text += sign p; skipped += SkippedPart p at
  mentions' = M.empty when no part is on its way

applyEdit v splices d lt
  | v < version = EOOlder
  | v == version = EOCurrent
  | v == version + 1, complete, not editSkipped, Just t' <- applySplices splices text, all (== textDigest t') d
      = EOApplied lt {text = t', version = v, digest = d}
  | otherwise = EOSkipped lt {editSkipped = True}

replaceText ps t mentions lt
  | version ps <= version (parts lt) = Nothing
  | otherwise = Just (newLongText ps t mentions)       -- clears skipped and editSkipped
```

The caller calls `skipPartsOnWay` before `applyEdit` when the edit came on the route of the head (section 3.2), so that `applyEdit` never sees parts on their way of the same route.

### 3.2. The route of a message

```
sameRoute head msg = isJust (forwardedByMember head) == isJust (forwardedByMember msg)
```

`forwardedByMember` of the item is `CIMeta.forwardedByMember` (`Messages.hs:542`), of the message `RcvMessage.forwardedByMember` (`:1246`). In channels every message is forwarded by a relay, so every message is on the route of its head. In groups without relays, a message on the members' own connection after a head forwarded by an admin is on another route (part 1, section 6), and does not show the parts as lost (R21).

### 3.3. The sender

```mermaid
flowchart TD
  T["Text of a new item or of an edit"] --> C{"Edit of a text of more than one part?"}
  C -->|"yes"| S{"Splices fit one message and are shorter than the new text?"}
  S -->|"yes"| ED["x.msg.edit, version + 1"]
  S -->|"no"| N2{"Up to 8 parts?"}
  N2 -->|"yes"| HW["x.msg.update with parts, version + 1: the head and parts 2..n, or count 1"]
  N2 -->|"no"| E["SELargeMsg, today's alert"]
  C -->|"no"| F{"Fits one message?"}
  F -->|"yes, no version"| ONE["x.msg.new or x.msg.update, as now"]
  F -->|"yes, item with a version"| V1["x.msg.update with parts {count = 1, version + 1}"]
  F -->|"no"| ON{"Toggle on?"}
  ON -->|"no"| E
  ON -->|"yes"| N{"Up to 8 parts?"}
  N -->|"no"| E
  N -->|"yes"| H["the head and parts 2..n: version 0 for a new item, version + 1 for an edit"]
```

An item without a version is at version 0, so its first edit with parts states version 1. An edit of a text of one part is sent with the whole text (part 1, section 7).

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
  C->>I: newTextEvents on pq mc
  I->>I: splitText fits text: 3 parts
  I-->>C: XMsgNew head, XMsgPart 2, XMsgPart 3
  C->>I: sendDirectContactItemMessages / sendGroupItemMessages
  I->>S: createSndMessages: 3 messages, each with its tag
  I->>G: sendMessagesB, one call: head with notification, parts without
  C->>S: saveSndChatItems: one item, MsgPartsState complete, the head and parts linked
  C-->>A: CRNewChatItems, one item
```

`fits k p` encodes the message of part `k` with text `p` by `encodeChatMessage` (`Protocol.hs:1056`) and a shared message ID of the generated length, and is True when:

```
length of the JSON + maxSignaturePrefix <= maxEncodedMsgLength        -- room for a signature in a binary batch
on a PQ connection: length of the compressed JSON <= maxEncodedMsgLengthPQ
```

`maxSignaturePrefix` is the length of the signature prefix of `encodeBatchElement` (`Messages/Batch.hs:46-49`) with one Ed25519 signature; every head and edit leaves room for it, signed or not. Part 1 is measured with `olderAppsText` appended. Boundaries are part 1's (section 7): before the last line break that fits, after the last space, between characters, and never inside a character or before a combining mark; a part is never empty.

### 4.2. Receiving parts, direct and group

```mermaid
sequenceDiagram
  participant N as Agent
  participant R as Subscriber.hs
  participant P as Messages/Parts.hs
  participant S as Store
  participant A as App, plugin, bot
  N->>R: x.msg.new with parts {count 3, version 0}
  R->>R: skip parts on their way of the author (D30)
  R->>P: newLongText
  R->>S: create item: text without olderAppsText, msg_parts, on way
  R-->>A: newChatItems, msgParts {count 3, received 1}
  N->>R: x.msg.part 2
  R->>S: getMsgPartsState, item by shared ID and author
  R->>P: placePart 0 2 text
  R->>S: update content, text, msg_parts, link the message
  R-->>A: chatItemUpdated, received 2
  N->>R: x.msg.part 3
  R->>P: placePart 0 3 text: complete
  R->>S: update, mentions resolved for the whole text, on way cleared
  R-->>A: chatItemUpdated, received 3: the plugin passes the prompt
```

Item updates by parts emit `CEvtChatItemUpdated`, as updates do (`Subscriber.hs:2168`, `:2473`), without a new notification, and are not versions in `chat_item_versions`. Each placed part re-resolves the mentions of the head with the text so far (`getRcvCIMentions`, `Library/Internal.hs:338`; `updateGroupCIMentions` and `updateGroupCIUserMention`, `Store/Messages.hs:2865`, `:2881`), so that a mention in a later part counts when its part is placed.

### 4.3. Channels and groups through admins

```mermaid
sequenceDiagram
  participant O as Owner's core
  participant R as Relay's core
  participant M as Subscriber's core
  O->>O: relays below msgPartsVersion: CEMsgPartsRelays
  O->>R: head, parts 2..n, one call
  R->>R: head: item created, task of the item
  R->>M: forwarded head
  R->>R: part k: placed, task with the item's context
  R->>M: forwarded part k
  Note over R,M: history for a new member: head and parts of the current text, re-encoded, or the signed head or edit in its original bytes
```

`groupMessagePart` returns `infoToDeliveryContext` of the item's scope, as `groupMessageFileDescription` does (`:2050`); a relay forwards a part when its item exists and the part is placed or is a duplicate of a placed part. An admin of a group without relays forwards parts and edits as it forwards `x.msg.update` (`memberSendAction`, `Library/Internal.hs:2903`).

### 4.4. Edits

```mermaid
sequenceDiagram
  participant A as App
  participant C as Commands.hs: APIUpdateChatItem
  participant P as Messages/Parts.hs
  participant R as Recipient's Subscriber.hs
  A->>C: new text of an item with parts
  C->>P: textSplices old new
  alt splices fit one message and are shorter than the text
    C->>R: x.msg.edit version + 1, digest
    R->>R: same route: skipPartsOnWay
    R->>P: applyEdit
  else
    C->>R: x.msg.update with parts version + 1, x.msg.part 2..n
    R->>P: replaceText
  end
```

`textSplices` trims the common prefix and suffix of the two texts and returns one splice for the middle, or none; the type allows a finer diff later without a protocol change. Versions of an edited item are recorded as now (`addInitialAndNewCIVersions`, `Store/Messages.hs:2641`).

### 4.5. Forwarding

```mermaid
flowchart LR
  P["APIPlanForwardChatItems"] --> W{"an item with parts on their way"}
  W -->|"yes"| FW["FCPartsOnWay: Forward now / Wait"]
  W -->|"no"| FF{"a file issue, as now"}
  FF -->|"yes"| FILE["today's file confirmations"]
  FF -->|"no"| SK{"an item with lost parts"}
  SK -->|"yes"| FS["FCPartsSkipped: Cancel / Forward"]
  SK -->|"no"| GO["no confirmation"]
```

A forwarded item is sent with its item text, signs of lost parts included, and is split as a new text (R6).

## 5. Protocol and API

JSON, with the fields new in this plan:

```
x.msg.new      {"msgId": ..., "event": "x.msg.new", "params": {"content": {"type": "text", "text": "<part 1>\n!- ... (long message, upgrade the app)!"},
                 "parts": {"count": 3, "version": 0, "olderAppsText": 41, "digest": "<base64url>"}}}
x.msg.part     {"msgId": ..., "event": "x.msg.part", "params": {"msgId": "<item ID>", "version": 0, "part": 2, "text": "..."}}
x.msg.edit     {"msgId": ..., "event": "x.msg.edit", "params": {"msgId": "<item ID>", "version": 1,
                 "splices": [{"at": 120, "remove": 5, "insert": "fixed"}], "digest": "<base64url>"}}
x.msg.update   as now, with "parts" for an edit with the whole text of a long item
CIMeta         "msgParts": {"count": 3, "received": 2, "skipped": [], "editSkipped": false}
Format         {"type": "partSkipped", "part": 3}
```

Compatibility:

```
older core, x.msg.new with parts       part 1 and the text for older apps, as now; the field is ignored (deriveJSON, Protocol.hs:995)
older core, x.msg.part, x.msg.edit     events of an unknown type: messageError, not shown (Subscriber.hs:617, 1142)
older admin, unsigned head             re-encoded without parts: new members see part 1 and the small line
older admin, signed head               original bytes: new members see part 1 with parts on their way until the author's next message
older relay                            the owner's core refuses the post (R9, Q26)
remote desktop, older mobile           msgParts absent: an item drawn as now
bots and the plugin                    newChatItems with msgParts; chatItemUpdated per part
```

The docs of the API are regenerated: `bots/api/TYPES.md`, `COMMANDS.md`, the TypeScript types (`packages/simplex-chat-client/types/typescript/src/types.ts`) and the Python types, from `bots/src/API/Docs/Types.hs` (`:217`, `:300`, `:482`) and `Commands.hs`; `APISetSendMsgParts` is a documented command, for bots (R16). The protocol docs: `docs/protocol/simplex-chat.md` and `simplex-chat.schema.json`, for `parts`, `x.msg.part` and `x.msg.edit`.

## 6. Database

Migration `M2026MMDD_msg_parts`, SQLite and Postgres, named with the date of its merge and ordered after `M20261113_item_priority`; registered in both `Migrations.hs` and `simplex-chat.cabal`.

```sql
-- up
ALTER TABLE chat_items ADD COLUMN msg_parts TEXT;               -- MsgPartsState JSON; NULL: one part, no version
ALTER TABLE chat_items ADD COLUMN msg_parts_on_way INTEGER;     -- 1 while parts are on their way; NULL otherwise
CREATE INDEX idx_chat_items_msg_parts_on_way
  ON chat_items(user_id, contact_id, group_id, group_member_id)
  WHERE msg_parts_on_way = 1;

-- down
DROP INDEX idx_chat_items_msg_parts_on_way;
ALTER TABLE chat_items DROP COLUMN msg_parts_on_way;
ALTER TABLE chat_items DROP COLUMN msg_parts;
```

Postgres: `msg_parts TEXT`, `msg_parts_on_way SMALLINT`. `chat_schema.sql` and `chat_query_plans.txt` are regenerated by the schema and query plan tests. The messages of parts and edits are linked to their item in `chat_item_messages`, as the messages of updates are (`insertChatItemMessage_`, `Store/Messages.hs:2639`), so that they are deleted with it. `getPendingGroupMessages` (`:377`) reads `chat_msg_event` for `msgEventTag`.

## 7. Changes by module

Core:

```
Protocol.hs                MsgParts, XMsgPart, XMsgEdit, Splice; tags, parser (:1503), encoder (:1596);
                           properties of section 1.1; msgPartsVersion, maxMsgParts
Messages/Parts.hs          new: section 2.1
Messages.hs                CIMeta.msgParts, mkCIMeta (:555); SndMessage.msgEventTag
Messages/Batch.hs          unchanged: MsgBatch keeps its SndMessage list
Markdown.hs                Format.PartSkipped; markdownText (:998) renders it as its sign
Controller.hs              sendMsgParts, APISetSendMsgParts, FCPartsOnWay, FCPartsSkipped, CEMsgPartsRelays
Chat.hs                    sendMsgParts <- newTVarIO False (:216)
Store/Messages.hs          section 2.2; msg_parts in item creation (:611) and the UPDATE statements (:2635, :2851)
Library/Internal.hs        section 2.3; batchMsgFlags in batchSendConnMessagesB (:2545) and sendGroupSignedMessages_
                           (msgBatchMBR); sendHistory (:1421): heads and parts of long items
Library/Commands.hs        section 2.5; APISetSendMsgParts (:674, parser :6922); APIUpdateChatItem (:824) for direct
                           and group items, local items unchanged; APIPlanForwardChatItems (:1080); relay version
                           check in sendGroupContentMessages (:5125)
Library/Subscriber.hs      section 2.4; dispatch of XMsgPart and XMsgEdit in direct processEvent (:596),
                           group processEvent (:1093) and processForwardedMsg (:4153); heads in newContentMessage (:1980),
                           newGroupContentMessage (:2282), messageUpdate (:2127), groupMessageUpdate (:2373);
                           contentChanged for both events (:1147)
View.hs                    an incomplete item: " (part 2 of 5)"; a lost part: the sign as text; a skipped edit: " (edit skipped)"
```

Apps:

```
Kotlin model               CIMsgParts, CIMeta.msgParts, Format.PartSkipped (style: Color.Red, italic, as IntegrityErrorItemView.kt:57),
                           ForwardConfirmation.PartsOnWay/PartsSkipped, CC.ApiSetSendMsgParts ("/_send_parts")
Kotlin TextItemView        dots while parts are on their way: the typing indicator (:98-113) after the text or after "Read more",
                           animated while meta.recent (ChatModel.kt:4205), still (light weights) otherwise
Kotlin CIMetaView          editSkipped: ic_edit in Color.Red in place of the grey pencil (:101-103)
Kotlin ChatItemView        tap on an item with editSkipped: alert "Edit skipped" (as sigMissingInfo, :136-144)
Kotlin ChatView            forward alerts for the new confirmations (:3743-3810)
Kotlin DeveloperView       toggle "Send long messages in parts" under developer tools (:61-62); Core.kt:154 sends it at start
iOS                        the same in ChatTypes.swift, MsgContentView.swift (:15-25, :53-105, messageText), CIMetaView.swift
                           (:138-140), FramedItemView.swift (:147), ChatView.swift (:1571-1633), DeveloperView.swift (:46-58),
                           SimpleXAPI.swift (:2393)
strings                    "Edit skipped", "An edit of this message didn't arrive. Its text may be out of date.",
                           "part %d skipped", "%d message(s) are still being received. Forward the received text?",
                           "A part of %d message(s) was lost. Forward the received text?", "Forward now", "Wait",
                           "Send long messages in parts"
```

The Read more plan (`plans/2026-12-07-read-more/`) folds the item and places the signs after "Read more" when folded.

Plugin and libraries:

```
hub.ts:494, :503           an item with parts on their way is kept as a live item is (keepLive) and passed when none is on its way
main-group.ts:132          the same for the main group
simplex-chat-nodejs        no change: the core splits the text
```

## 8. Tests

Haskell, `tests/`:

```
MessagePartsTests.hs (new)   the laws of section 2.1, with QuickCheck generators of texts with 4-byte characters,
                             control characters, combining marks and long lines without spaces
ProtocolTests.hs             x.msg.part, x.msg.edit, parts in x.msg.new and x.msg.update: encoded and parsed;
                             out-of-bound values rejected
MarkdownTests.hs             olderAppsText parsed by the current parser: closed code block, then Small
MessageBatching.hs           batchMsgFlags: a batch of parts only has no notification
```

`tests/ChatTests/`, one test for each rule:

```
R1  Direct.hs     a 40 KB text with the toggle on: one item at the sender and the recipient, the whole text
R2  Direct.hs     the recipient's item after the head: received 1 of 3; after the parts: complete
R3  Direct.hs     the head is sent with notification, parts without (agent message flags)
R4  Direct.hs     an edit of one word: one x.msg.edit; a 20 KB paste: x.msg.update with parts
R5  Direct.hs     a reply to a 40 KB item: the quote is 1,000 characters
R6  Groups.hs     forwarding a long item: sent in parts; with the toggle off: refused
R7  Direct.hs     a text over 8 parts, and a long text with the toggle off: SELargeMsg
R8  Direct.hs     a peer at the previous chat version: part 1 and the small line; a part 1 ending inside a code block: the closing line
R9  ChatRelays.hs two relays: a long post received whole; a relay at the previous version: CEMsgPartsRelays with its name
R10 Groups.hs     a signed group: the item verified when complete; with a lost part: no mark
R11 Direct.hs     a live message grown over two parts
R12 plugin        sending unchanged: its existing tests of long answers in several messages
R13 (API)         recorded responses for the app tests, below
R14 apps          app tests below
R15               the Read more plan
R16 Direct.hs     /_send_parts on and off
R17 plugin        unit test: an item with parts on its way is not prompted until complete
R18 Direct.hs     an image with a long caption: the file in the head only
R19 ChatRelays.hs a relay with the toggle off forwards parts and sends them in history
R20 Groups.hs     forward plan of an item with parts on their way: FCPartsOnWay; with a lost part: FCPartsSkipped
R21 Groups.hs     part 3 dropped by a test hook: part 4 shows part 3 lost; part 3 received later is not placed;
                  a message of the author after the head shows the rest lost; a message on another route does not
R22 (laws)        MessagePartsTests
R23 Groups.hs     an edit missed by one member: editSkipped; an edit with the whole text clears it
```

Apps, on the core's recorded responses (`docs/CONTRIBUTING.md`, "Pull requests and CI"): an item with parts on their way (dots), with a lost part (red line, folded and in place), with editSkipped (red pencil and alert), and the two forward alerts; snapshot tests in both apps.

## 9. Order of work

```mermaid
flowchart LR
  PR1["1. Core: protocol, Parts module, store, sending and receiving, history, relays, API docs; tests of section 8"] --> PR2["2. Apps: model, dots, red line, red pencil, alerts, developer toggle; app tests"]
  PR1 --> PR3["3. Plugin: hold items with parts on their way"]
  PR2 --> REL["Release: sending behind the toggle"]
  PR3 --> REL
  REL -.-> NEXT["One version later: sending on for everyone (D34)"]
```

Each pull request is testable on its own: the core with its tests and the terminal app; the apps on recorded responses of the core of pull request 1; the plugin with its unit tests. The Read more plan is built before or with pull request 2, as the signs are placed after its "Read more".
