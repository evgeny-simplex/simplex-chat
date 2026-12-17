# Specification

## 1. Types

src/Simplex/Chat/Delivery.hs:

```haskell
data DeliveryJobSpec
  = DJDeliveryJob {includePending :: Bool}
  | DJRelayRemoved
  | DJModerators
  | DJReaction

data DeliveryJobSpecTag
  = DJSTDeliveryJob
  | DJSTRelayRemoved
  | DJSTModerators
  | DJSTReaction

data MessageDeliveryJob = MessageDeliveryJob
  { jobId :: Int64,
    jobScope :: DeliveryJobScope,
    senderGMIds :: [GroupMemberId],
    body :: ByteString,
    anonymousBody_ :: Maybe ByteString,
    notification :: Bool,
    cursorGMId_ :: Maybe GroupMemberId
  }
```

- `DJSTReaction` is encoded as `reaction`.
- `jobSpecImpliedPending DJReaction = False`.
- `anonymousBody_` is `Just` in `DJReaction` jobs only.

src/Simplex/Chat/Store/Delivery.hs:

```haskell
createMsgDeliveryJob :: DB.Connection -> GroupInfo -> DeliveryJobScope -> [GroupMemberId] -> Bool -> ByteString -> Maybe ByteString -> IO ()
```

src/Simplex/Chat/Store/Messages.hs:

```haskell
setGroupReaction :: DB.Connection -> GroupInfo -> Maybe GroupMember -> Maybe MemberId -> SharedMsgId -> Bool -> MsgReaction -> Bool -> MessageId -> UTCTime -> IO ()
```

`Nothing`: a reaction forwarded as the channel.

src/Simplex/Chat/Library/Subscriber.hs:

```haskell
groupMsgReaction :: GroupInfo -> Maybe GroupMember -> SharedMsgId -> Maybe MemberId -> Maybe MsgScope -> MsgReaction -> Bool -> RcvMessage -> UTCTime -> CM (Maybe DeliveryTaskContext)
```

Apps, in the body of `GroupInfo`:

```swift
public var showReactionMembers: Bool { !useRelays || isOwner }
```

```kotlin
val showReactionMembers: Boolean get() = !useRelays || isOwner
```

## 2. State machines

Reaction rows of one item and one reaction at a member, for events forwarded as the channel:

| Rows received | Event | Rows received after |
|---|---|---|
| `n`, of them `k` without sender | added | `n + 1`, of them `k + 1` without sender |
| `n ≥ 1`, of them `k ≥ 1` without sender | removed | `n - 1`, of them `k - 1` without sender |
| `n ≥ 1`, all with sender | removed | `n - 1`, one row with sender deleted |
| `0` | removed | `0` |

The rows of the member's own reactions are not changed by these events.

Relay, task worker, for tasks of `DJReaction`:

```
tasks <- next new tasks of the scope
named <- batch of tasks, each with its sender (FwdMember)
anonymous <- batch of the same tasks:
  FwdChannel, the message re-encoded without signature, with the relay's chat version range
job tasks <- the tasks whose elements fit into both batches
create job (DJReaction, senders of job tasks, named, Just anonymous)
the other tasks stay new
```

Relay, job worker, `DJReaction` in a channel, for each recipient `r` of a page:

```
memberRole r == GROwner -> the pieces of DJDeliveryJob: senders' profiles new to r, then named
otherwise               -> anonymous
relation marks          -> owners of the page only
anonymousBody_ == Nothing -> job error "reaction job without anonymous body"
```

Member, `x.msg.react` forwarded with `FwdChannel`:

```
group without relays                     -> message error "requires author", as before
scope of a chat with admins              -> ignored
item in a chat with admins               -> ignored
item found, reactions allowed:
  added   -> row without sender
  removed -> delete one received row of this reaction, a row without sender first
  event chatItemReaction with direction CIChannelRcv
item not found -> row without sender, as for a reaction with sender
```

Member other than an owner, in a channel, `x.msg.react` with a sender, removed,
when the sender has no row of this reaction: the removal without sender above.
Such a removal comes from a relay of an earlier version after an add without sender from another relay.

`groupMsgReaction` returns, for a reaction with sender:
- `DJSGroup DJReaction` in a channel, for a reaction outside chats with admins;
- the delivery context of today otherwise.

Reactions of a blocked member reach moderators with the sender, as its other messages (`moderatorsTask`).

## 3. Flows

```mermaid
sequenceDiagram
  participant C as Subscriber
  participant R as Relay
  participant DB as Relay database
  participant A as Owners
  participant M as Other members
  C->>R: x.msg.react
  R->>DB: delivery task, DJReaction
  R->>DB: delivery job: named and anonymous bodies
  loop pages of recipients
    R->>A: profiles new to the owner, named body
    R->>M: anonymous body
  end
  M->>M: count + 1
  A->>A: count + 1, sender in the list
```

A job with one sender excludes the sender from its recipients (`getGroupMembersByCursor`).
In a job with several senders, each sender receives its own reaction in the anonymous body,
and drops it as a duplicate of its sent message (`createNewRcvMessage`, the same shared message ID).

## 4. Protocol and API

- Messages, encodings and the chat protocol version are unchanged.
- Reactions to members other than owners are forward elements with `channelFwd` and a plain JSON element.
- The relay puts `x.grp.mem.new` of the senders into the bodies for owners only.
- `APIGetReactionMembers` returns the reactions with a sender, to members of every role;
  the apps show the list to owners only.
- Documents:
  - docs/protocol/channels-protocol.md: "Message forwarding" and "Delivery pipeline": the `reaction` job,
    its two bodies, the recipients of each, and `anonymous_body`;
  - docs/protocol/simplex-chat.md, `x.msg.react`: reactions in channels;
  - docs/protocol/channels-overview.md, threat model: a relay can name the sender of a reaction to subscribers;
    reactions are anonymous to subscribers when every relay of the channel runs this version;
  - docs/guide/channels.md: subscribers see reaction counts, the owner also sees who reacted (Q3).

## 5. Database

Migration `M2026MMDD_delivery_anonymous_body`, dated after `M20261124_chat_list_indexes`:

```sql
-- SQLite
ALTER TABLE delivery_jobs ADD COLUMN anonymous_body BLOB;
-- PostgreSQL
ALTER TABLE delivery_jobs ADD COLUMN anonymous_body BYTEA;
```

The down migrations drop the column.

- The column is added on every client; only relays write it.
- After a downgrade, tasks and jobs with the tag `reaction` are marked failed by the earlier code
  (`toJobScope_` returns `Nothing`), and these reactions are not delivered.

Queries:

```sql
-- getReactionMembers
SELECT group_member_id, reaction_ts
FROM chat_item_reactions
WHERE group_id = ? AND shared_msg_id = ? AND reaction = ? AND group_member_id IS NOT NULL;

-- setGroupReaction, Nothing, added
INSERT INTO chat_item_reactions
  (group_id, group_member_id, item_member_id, shared_msg_id, reaction_sent, reaction, created_by_msg_id, reaction_ts)
VALUES (?,NULL,?,?,0,?,?,?);

-- setGroupReaction, Nothing, removed
DELETE FROM chat_item_reactions
WHERE chat_item_reaction_id = (
  SELECT chat_item_reaction_id
  FROM chat_item_reactions
  WHERE group_id = ? AND shared_msg_id = ? AND item_member_id IS NOT DISTINCT FROM ?
    AND reaction_sent = 0 AND reaction = ?
  ORDER BY group_member_id IS NULL DESC
  LIMIT 1
);
```

`createMsgDeliveryJob` and `getNextDeliveryJob` write and read `anonymous_body`.
Schema dumps and query plans are regenerated by CI.

## 6. Changes by module

- `src/Simplex/Chat/Delivery.hs`: section 1.
- `src/Simplex/Chat/Store/Delivery.hs`:
  - `jobScopeRow_`, `toJobScope_`: `DJReaction`;
  - `createMsgDeliveryJob`, `getNextDeliveryJob`: `anonymous_body`.
- `src/Simplex/Chat/Store/Messages.hs`: `setGroupReaction`, `getReactionMembers`.
- `src/Simplex/Chat/Library/Subscriber.hs`:
  - `groupMsgReaction`: `Maybe GroupMember`, the path without sender, `DJReaction` in channels;
  - `processEvent`: `Just m''`;
  - `processForwardedMsg`: `XMsgReact` passes `author_`;
  - `runDeliveryTaskWorker`: `DJReaction`;
  - `runDeliveryJobWorker`: `DJReaction`, recipients' bodies and relation marks.
- `src/Simplex/Chat/Library/Commands.hs`: `setGroupReaction` with `Just membership`;
  `createMsgDeliveryJob` with `Nothing` for the relay removal.
- Migrations: two modules, registered in both `Migrations.hs`, in simplex-chat.cabal.
- `apps/ios/SimpleXChat/ChatTypes.swift`: `showReactionMembers`.
- `apps/ios/Shared/Views/Chat/ChatView.swift`: the group reaction context menu only when `showReactionMembers`.
- `apps/multiplatform/.../model/ChatModel.kt`: `showReactionMembers`.
- `apps/multiplatform/.../views/chat/item/ChatItemView.kt`: `showReactionsMenu` returns when not `showReactionMembers`.
- Documents: section 4.

Reused from the branch f/channel-reactions-visibility, after review:
- `DJReaction` with the tag `reaction`;
- one job with two bodies;
- `groupMsgReaction` with `Maybe GroupMember` and the event direction `CIChannelRcv`;
- rows without sender, and the removal of one row;
- the conditions of the apps;
- the test expectations.

## 7. Tests

| Rule | Test |
|---|---|
| R1, R2 | "should hide subscriber reactor identity from other subscribers": the owner receives `#team cath> > hello`, other subscribers `#team> > hello` without an introduction of cath |
| R1 | `testChannels1RelayDeliver`, `testChannels1RelayDeliverNotification`, `testChannels1RelayDeliverLoop`, `testChannels2RelaysDeliver`, `testChannels2RelaysIncognito`, `testChannelOwnerReaction`, `testChannelReactionAttribution`: subscribers receive the reaction without sender and without its profile |
| R3 | in the first test: `-1 #team hello` of cath; the count drops to 0 at the owner and at the subscribers |
| R3 | a subscriber with a reaction row with sender, inserted in its database, receives a removal without sender; the count drops to 0 |
| R2, R4 | `/_reaction members` of the owner lists cath; of another subscriber, nothing |
| R4 | app fixtures: the owner's and a subscriber's group info of a channel, recorded in tests/fixtures/api/reactions; Kotlin desktopTest and iOS SimpleX Unit Tests check `showReactionMembers` |
| R5 | `testSetGroupMessageReactions`, `testGroupMsgForwardReaction`: unchanged |
| R5 | new: a subscriber reacts in its chat with admins of a channel; the moderator receives the reaction with the sender |
| R6 | a subscriber with the previous version (`testCfgVPrev`) receives a reaction without sender and shows no item; the owner receives it with the sender |
| R3 | a subscriber joins after a reaction; a later reaction is counted; the earlier one is removed; the count follows Q3 |
| R7 | a forwarded reaction without sender in a group without relays: message error, no row |

Reduced build selection:

```
/channels/
/group message reactions/
/group message forwarding/
/group scoped messages/
/Schema dump/
/Save query plans/
```

plus the pattern of the app fixture test.

## 8. Order of work

One pull request in simplex-chat/simplex-chat, with its first commit this plan:
1. core: relay delivery, receiving, store, migration, tests;
2. apps: `showReactionMembers`, menus, app fixture tests;
3. documents.
