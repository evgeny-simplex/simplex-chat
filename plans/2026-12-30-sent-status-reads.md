# Item status reads for SENT and receipts

## Problem

For each `SENT` of a sent message and for each delivery receipt,
the core reads in full every chat item of the agent message:
its row, files, quote, member and content, parsed with its markdown
(`getDirectChatItemsByAgentMsgId`, src/Simplex/Chat/Store/Messages.hs:2748-2751;
`getGroupChatItemsByAgentMsgId`, :3184-3187).
From these items it uses only the item ID, the direction and the status
(`updateDirectItemsStatus'`, src/Simplex/Chat/Library/Subscriber.hs:4253-4264;
`updateGroupItemsStatus`, :4275-4301).
A group message sent to 19 members brings 19 `SENT` and 19 receipts, so its item is read 38 times.
When the status changes, `updateDirectChatItemStatus` and `updateGroupChatItemStatus` read the item again,
with its reactions, for the event to the apps (Store/Messages.hs:2608-2613, :2825-2830).

| Event | Caller | Function |
|---|---|---|
| `SENT`, contact | Subscriber.hs:711 | `updateDirectItemsStatus'` |
| `MWARN`, `MERR`, contact | :765, :768 | `updateDirectItemStatus` |
| `MERRS`, contact | :773 | `updateDirectItemsStatusMsgs` |
| receipt, contact | :4224 | `updateDirectItemStatus` |
| `SENT`, group member | :1218 | `updateGroupItemsStatus` |
| receipt, group member | :4233 | `updateGroupItemsStatus` |

`updateDirectItemStatus` and `updateDirectItemsStatusMsgs` call `updateDirectItemsStatus'` (:4239, :4247).

## Change

- `getDirectSndItemStatusesByAgentMsgId` and `getGroupSndItemStatusesByAgentMsgId` replace the two full reads:
  `chat_item_id` and `item_status` of the sent items of the agent message,
  with the user and chat filters of the full reads, and `item_sent` of a sent item.
- `updateDirectItemsStatus'` and `updateGroupItemsStatus` take these statuses
  and read the item only when its status changes, as before.
- That read is caught: an item that the full read rejected is skipped, as before.

```mermaid
sequenceDiagram
  participant A as agent
  participant C as core
  participant D as database
  A->>C: SENT or receipt of an agent message
  C->>D: item IDs of the agent message
  Note over C,D: before: each item in full<br>after: item ID and status of each sent item
  C->>D: member status, status counts (group)
  alt the item status changes
    C->>D: item in full, with reactions; status written
    C-->>C: chatItemsStatusesUpdated to the apps
  end
```

## Effects

- The apps get the same items in `chatItemsStatusesUpdated`.
- A sent item that the full read rejects (`badItem`, Store/Messages.hs:2372-2381 for contacts, :2462-2477 for groups):
  its content of the received direction, or the status of its file of the received direction.
  Before, its `SENT` and receipts changed nothing;
  after, the member status of a group item and `via_proxy` are written, and the item status is not.

## Open pull requests

- #8555 (messages of up to 16,000 characters) rewrites the same store functions and `updateItem`,
  with the message ID and the continuations of each item:
  whichever merges second reworks `getSndItemStatusesByAgentMsgId` to return them.
- #7453 (broadcast feed) splits `getChatItemIdsByAgentMsgId` by chat column.

## Tests

- The suites of direct and group messages, with the delivery receipt tests
  (`/SimpleX chat client/direct tests/delivery receipts/`, `/SimpleX chat client/group tests/group delivery receipts/`).
- The query plans, for the two new queries.
- A/B of allocation against master, with the method of the costs page.

## Results

- Reduced build 52844633807, SQLite: 508 of 509 examples passed;
  the query plans test failed for the two new queries,
  whose plans are committed (`SEARCH chat_items USING INTEGER PRIMARY KEY`).
- A/B on an x86-64 builder, CLI builds of master 55fd5cdf9d with and without the change,
  a group of 20 with delivery receipts and a direct pair, allocation per message from `+RTS -s`:

  | Unit | Master | Change |
  |---|---|---|
  | group message sent to 19 members, with its 19 receipts | 54.4 MiB | −3.71 MiB (−6.8%) |
  | direct message sent, with its receipt | 3.59 MiB | −106 KiB (−2.9%) |
  | group message received | 2.59 MiB | unchanged |
  | direct message received | 2.64 MiB | unchanged |
