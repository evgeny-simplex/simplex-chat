# Each session is a topic inside one group

Part 1 of the plan, for people. Decisions: [2-decisions.md](2-decisions.md). Open questions: [questions.md](questions.md).

A rule with a question in its source is a proposal until that question is answered: it states the recommended option.

Words: a *Claude Code session* is one conversation of Claude Code; a *session* is a part of a group with its own messages, as a chat with admins is (D2). In Claude Control, each session contains the messages of one Claude Code session. The apps call sessions "Sessions" (D5).

Paths: plugin `packages/simplex-chat-mcp/`; core `src/Simplex/Chat/`; Android and desktop `apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/`.

## 1. Problem

Each Claude Code session gets a SimpleX group of its own: a row in the chat list, an invitation to each owner, a `/join` for everyone else. On this machine, 8 Claude Code sessions made 8 groups beside "Claude Control". The owner decided to move them into one group (D1).

![Today and after](images/1-01-today-after.svg)

| What | Today | Code |
|---|---|---|
| A Claude Code session starts | The service creates a group `N · NAME`, adds `User`, and invites the owners of Claude Control as owners | [src/hub.ts:1628-1646](../../packages/simplex-chat-mcp/src/hub.ts#L1628-L1646), [:1733-1745](../../packages/simplex-chat-mcp/src/hub.ts#L1733-L1745) |
| Other members of Claude Control | `/join N` sends an invitation to the session's group: as an admin, or as an owner to an owner | [src/hub.ts:1682-1693](../../packages/simplex-chat-mcp/src/hub.ts#L1682-L1693), [:1052-1054](../../packages/simplex-chat-mcp/src/hub.ts#L1052-L1054) |
| Rights | Follow the role in the session's group; Claude posts them at each join and role change | [src/hub.ts:1057-1064](../../packages/simplex-chat-mcp/src/hub.ts#L1057-L1064), [src/control.ts:1105-1113](../../packages/simplex-chat-mcp/src/control.ts#L1105-L1113) |
| Claude Control's main chat | The board: one message per running session, edited as it changes, and a summary | [src/main-group.ts:171-191](../../packages/simplex-chat-mcp/src/main-group.ts#L171-L191) |
| Data of a Claude Code session | Approval mode, pending connections and the goal, in the custom data of its group | [src/hub.ts:127-132](../../packages/simplex-chat-mcp/src/hub.ts#L127-L132), [:1553-1556](../../packages/simplex-chat-mcp/src/hub.ts#L1553-L1556) |
| A message in a part of a group | The plugin reads only messages outside parts | [src/control.ts:802-804](../../packages/simplex-chat-mcp/src/control.ts#L802-L804) |
| Parts of a group in the core | One kind: chats with admins. The core sends their messages only to the apps that can read them; an older app fails to parse a message of an unknown kind of part. The `sessions` preference is reserved, off and hidden in the apps | [Messages.hs:119](../../src/Simplex/Chat/Messages.hs#L119), [Protocol.hs:233](../../src/Simplex/Chat/Protocol.hs#L233), [:1512](../../src/Simplex/Chat/Protocol.hs#L1512), [Library/Internal.hs:1999-2025](../../src/Simplex/Chat/Library/Internal.hs#L1999-L2025), [Types/Preferences.hs:284-299](../../src/Simplex/Chat/Types/Preferences.hs#L284-L299), [:799-801](../../src/Simplex/Chat/Types/Preferences.hs#L799-L801) |
| Chats with members in the apps | A bar under the group's name, "N chats with members", while they have new messages; a list of them; each opens as a chat; a flag on the group's row in the chat list, whose count includes the main chat only | [views/chat/ChatView.kt:1681-1754](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1681-L1754), [views/chat/group/MemberSupportView.kt](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/MemberSupportView.kt), [views/chatlist/ChatPreviewView.kt:395-396](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatPreviewView.kt#L395-L396), [Store/Messages.hs:931](../../src/Simplex/Chat/Store/Messages.hs#L931) |
| History for a new member | The last 100 items marked for history, all of the main chat | [Store/Messages.hs:3812-3836](../../src/Simplex/Chat/Store/Messages.hs#L3812-L3836) |

Real use on this machine, 2026-11-23 to 2026-12-06, from the transcripts of the 6 Claude Code sessions that have groups:

![Real use](images/1-02-real-use.svg)

## 2. User stories

| | Who, when | Outcome needed |
|---|---|---|
| U1 | The owner, running several Claude Code sessions | One chat, Claude Control, holds them all, each apart from the others |
| U2 | The owner, starting a Claude Code session | It is in Claude Control at once, with nothing to join or accept |
| U3 | A person the owner invited to Claude Control | Takes part in every session as their role there allows, without `/join` (D7) |
| U4 | The owner, on the phone or the desktop | Sees which sessions have new messages, and opens one |
| U5 | A person who joins Claude Control later | Sees the sessions and where each stands |

## 3. Product surface

| Where | Today | After |
|---|---|---|
| The chat list | Claude Control and one row per Claude Code session | Claude Control only (R1); what its count includes: Q3 |
| Claude Control's main chat | The board, the greeting, join posts | The board (R6), the greeting, join posts by role (R4) |
| Finding and opening a session | Its row in the chat list | Q4 |
| A session | The chat of its group | The same posts, in the same order and look (R2) |
| Who reads a session | Who joined its group | Q2 |
| Rights in a session | By the role in its group; `/join` gives admin | By the role in Claude Control (R4) |
| Account, model, effort, goal, recap | The session group's descriptions and the board | The board (R5) |
| Groups of Claude Code sessions from 0.3.x | — | They keep their messages; the Claude Code session continues in Claude Control at its next start (R7) |

The four questions, side by side: [1-03](images/1-03-what-is-built.svg) what is built, [1-04](images/1-04-who-reads.svg) who reads, [1-05](images/1-05-counts-and-history.svg) counts and history, [1-06](images/1-06-where-opened.svg) where sessions are opened.

## 4. Flows

```mermaid
sequenceDiagram
  participant CC as Claude Code
  participant S as plugin service
  participant C as core, Claude's profile
  participant A as members' apps
  CC->>S: session N starts
  S->>C: create session "N · NAME" in Claude Control
  C->>A: the session, to every member (Q2)
  A->>C: a prompt in session N
  C->>S: the message, with its session
  S->>CC: the prompt
  CC->>S: steps, cards, the answer
  S->>C: posts in session N
  C->>A: new messages in session N (Q3, Q4)
```

## 5. Principles and rules

| Rule | Stories | Source |
|---|---|---|
| R1. Each Claude Code session is a session of Claude Control: created at its start, named `N · NAME`, renamed with it. Nobody joins or accepts it. | U1, U2 | D1, D7; Q1 |
| R2. A session contains what a session's group contains today, in the same order and look: prompts, steps, cards, answers, goals and the line at each turn's end. Claude Control is created in the Flat layout, as session groups are. | U1 | D1 |
| R3. Every member of Claude Control reads every session. | U3 | D3, D7; Q2 |
| R4. Rights follow the member's role in Claude Control: owners and admins prompt, send the session's commands and approve; moderators, members and authors prompt; observers read. Claude posts a member's rights in the main chat when they join or their role changes, with today's posts of session groups and their `/observer` command. The greeting, the welcome message and the short description of Claude Control lose `/join` and the groups of sessions; all texts are drawn in [1-04](images/1-04-who-reads.svg). `/join N` and the invitations to owners end with the groups of sessions. | U3 | D7 |
| R5. A session has a name; the account, model, effort, goal and recap of its Claude Code session are shown on the board, as today. | U4, U5 | D8; Q1 |
| R6. The board stays in the main chat of Claude Control. | U4 | D8 |
| R7. A Claude Code session with a group from 0.3.x continues as a session of Claude Control at its next start or resume. Its group keeps the earlier messages; the service posts nothing more there. | U1 | D1 |
| R8. In the core, sessions are parts of groups: read by role, with no list of members per session, created by members whose role the group's `sessions` preference allows. Direct chats have none. In this step the apps show sessions and send in them; the plugin creates them through the API. | U1, U3 | D2, D3, D4, D5; Q1 |
| R9. A session's new messages are counted in Claude Control's count in the chat list, under the rules of silent and important messages; alerts follow each message's priority and the group's setting; a new member gets the list of sessions with the last message of each. | U4, U5 | Q3 |
| R10. A tap on the bar "Sessions" in Claude Control opens the list of sessions with their new messages; a tap on a session opens it as a chat titled with its name. | U4 | D5; Q4 |

## 6. System design

One kind of part is added to groups in the core and shown in the apps; the plugin's service binds each Claude Code session to one session of Claude Control instead of a group.

```mermaid
flowchart LR
  CC["Claude Code session N"] -->|"hooks, channel"| SV["plugin service: Claude Control, a session per Claude Code session"]
  SV -->|"create, rename; messages with the session's scope"| CORE["core: Claude's profile"]
  CORE -->|"session created; messages of the session"| APPS["members' apps: the main chat, the bar, the list, the session (Q4)"]
  APPS -->|"prompts, approvals in a session"| CORE
  CORE -->|"new items with the session's scope"| SV
  SV -->|"the prompt"| CC
```

| Component | Change |
|---|---|
| Core | A session kind of the group chat scope, beside chats with admins: its record, its messages, their recipients, the counts of Q3, its API; one chat protocol version |
| Apps | The bar, the list and the session view of Q4, reusing those of chats with members; the counts of Q3 |
| Plugin | A session of Claude Control per Claude Code session; routing by the session's scope; rights by the role in Claude Control; data of a Claude Code session in Claude Control's custom data |

## 7. Core types

With the recommended options, as declarations; part 3 gives them in full.

```haskell
-- Messages.hs: a session is one more kind of part of a group
data GroupChatScope
  = GCSMemberSupport {groupMemberId_ :: Maybe GroupMemberId}
  | GCSSession {groupSessionId :: GroupSessionId}

data GroupChatScopeInfo
  = GCSIMemberSupport {groupMember_ :: Maybe GroupMember}
  | GCSISession {groupSession :: GroupSession}

data GroupSession = GroupSession
  { groupSessionId :: GroupSessionId,
    sharedMsgId :: SharedMsgId, -- of the event that created it, the session's ID among members
    name :: Text,
    chatStats :: ChatStats
  }

-- Protocol.hs: a message of a session contains the session's ID
data MsgScope
  = MSMember {memberId :: MemberId}
  | MSSession {msgId :: SharedMsgId}

-- Controller.hs: the API the plugin uses; messages, reads and reactions take the chat reference #G(_session:ID)
APICreateGroupSession {groupId :: GroupId, name :: Text}
APIUpdateGroupSession {groupId :: GroupId, groupSessionId :: GroupSessionId, name :: Text}
APIGetGroupSessions {groupId :: GroupId}
```

```typescript
// plugin, src/files.ts: a Claude Code session is bound to a session of Claude Control; its 0.3.x group stays recorded (R7)
interface SessionFile {
  number: number
  name: string
  group?: number
  groupSession?: number
  // the other fields unchanged
}
```
