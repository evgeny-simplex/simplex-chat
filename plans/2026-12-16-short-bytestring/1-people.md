# Unpinned IDs in the chat core: for people

The agent's part of this change, with its rules and types:
https://github.com/evgeny-simplex/simplexmq/tree/ep/short-bytestring/plans/2026-12-16-short-bytestring

## 1. Problem

On iOS, the notification service is stopped by the system when its memory passes 25 MB, and the notifications it was showing are lost.
IDs kept in the core's memory are pinned: the collector cannot move them, and each one keeps its 4 KB block, and so its 1 MB megablock, from being freed.

## 2. User stories

- U1. An iOS user with the app in the background receives a notification for every message, also after many notifications in one run of the notification service.
- U2. A user with thousands of contacts and groups keeps the app running for days, and its memory does not grow with each message received.

## 3. Product surface

Nothing changes in what users see: the apps' API, the database and the chat protocol keep their bytes.
The change is measured: block fragmentation, live data and memory in use of the core while it receives messages, before and after, with the RTS options of the notification service.

## 5. Principles and rules

- R1 (U1, U2). The bytes of the apps' API, the database and the chat protocol are unchanged.
- R2 (U1, U2). The chat core keeps the agent's connection and file IDs as the agent returns them, unpinned, and converts them only where a library requires pinned bytes.
- R3 (U1). The same measurement runs on the base branch and on the change: the core receives messages as the notification service receives them, with its RTS options, and its results are in the pull request.

## 6. System design

```mermaid
flowchart LR
  agent["agent<br/>connection and file IDs, unpinned"] -->|"events"| chat["chat core<br/>AgentConnId, AgentSndFileId, AgentRcvFileId"]
  chat -->|"commands"| agent
  chat -->|"ToField, FromField"| db["chat database<br/>same bytes"]
  chat -->|"JSON, base64url"| apps["apps<br/>same JSON"]
```

## 7. Core types

From simplexmq:

```haskell
type ConnId = ShortByteString

type SndFileId = ShortByteString

type RcvFileId = ShortByteString
```

In the chat core, unchanged declarations over them:

```haskell
newtype AgentConnId = AgentConnId ConnId

newtype AgentSndFileId = AgentSndFileId SndFileId

newtype AgentRcvFileId = AgentRcvFileId RcvFileId
```
