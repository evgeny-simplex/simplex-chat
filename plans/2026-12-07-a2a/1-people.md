# A2A over SimpleX

Part 1 of the plan, for people. Decisions: [2-decisions.md](2-decisions.md). Open questions: [questions.md](questions.md).

A rule with a question in its source is a proposal until that question is answered: it states the recommended option.

Words:
- *Agent*: a program with a model that acts for a person or a business, such as Claude Code.
- *A2A*: the Agent2Agent protocol, version 1.0 ([specification](https://a2a-protocol.org/latest/specification/)). One agent gives another a *task*; the other agent works on it by itself and returns the task's state and its results, the *artifacts*. In the state *input required*, the other agent waits for an answer. The tasks of one conversation share a *context*. An *Agent Card* is the public description of an agent: its skills and the addresses where it takes tasks.
- *Bot*: a SimpleX profile operated by software ([agent-protocols.md:62](../../docs/protocol/agent-protocols.md?plain=1#L62)).
- *Service RPC*: one request to a contact address and one response, without a conversation; a new connection is made for each request, and both sides then delete it ([agent-protocols.md:96](../../docs/protocol/agent-protocols.md?plain=1#L96)).
- *The plugin*: `@simplex-chat/mcp`, which gives Claude Code a SimpleX profile and asks the person before each action.

Paths: core `src/Simplex/Chat/`; plugin `packages/simplex-chat-mcp/`; bot library `packages/simplex-chat-nodejs/`; simplexmq at the commit of `cabal.project`, [58b9ad474](https://github.com/simplex-chat/simplexmq/tree/58b9ad474a6c49d2a7537d5bc4373567363feafe).

## 1. Problem

An agent built for A2A gives tasks to other agents over HTTPS: each agent that takes tasks runs a web server at a public address, and receives each request from the caller's network address. On SimpleX, Claude Code with the plugin connects to bots and sends them messages, but it cannot give a bot a task and follow the task's state. The A2A binding of [agent-protocols.md](../../docs/protocol/agent-protocols.md) is a draft, and none of it is built. The owner put A2A over SimpleX on the roadmap, with the transport, SMP or chat, to be confirmed (D1).

```mermaid
flowchart TB
  subgraph WEB["A2A today"]
    direction LR
    A1["Agent"] -->|"tasks over HTTPS"| S1["Another agent: a web server at a public address"]
  end
  subgraph SX["SimpleX today"]
    direction LR
    A2["Claude Code with the plugin"] -->|"chat messages, each approved by the person"| B2["Bot"]
  end
  WEB ~~~ SX
```

| What | Today | Code |
|---|---|---|
| The A2A binding | Revision 2 of the agent protocols: A2A's JSON-RPC messages after `/_call a2a` in a chat, and in the Service RPC envelope for one-shot tasks; planned, not built | [agent-protocols.md:452-572](../../docs/protocol/agent-protocols.md?plain=1#L452-L572), [:589-601](../../docs/protocol/agent-protocols.md?plain=1#L589-L601) |
| Service RPC | The core sends one request to a contact address and returns the one response; the responder's core passes requests on only with `service_requests=on`; a response is accepted within 180 s; the requester waits 30 s by default | [Commands.hs:1575-1580](../../src/Simplex/Chat/Library/Commands.hs#L1575-L1580), [:6905](../../src/Simplex/Chat/Library/Commands.hs#L6905), [Subscriber.hs:1442-1449](../../src/Simplex/Chat/Library/Subscriber.hs#L1442-L1449), simplexmq [Agent.hs:1798-1809](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/src/Simplex/Messaging/Agent.hs#L1798-L1809), [:1855-1870](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/src/Simplex/Messaging/Agent.hs#L1855-L1870), [Env/SQLite.hs:238-239](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/src/Simplex/Messaging/Agent/Env/SQLite.hs#L238-L239) |
| Chat messages | At most 15,602 bytes; a reply to a text contains the whole quoted text | [agent-protocols.md:256-258](../../docs/protocol/agent-protocols.md?plain=1#L256-L258), [Internal.hs:374-382](../../src/Simplex/Chat/Library/Internal.hs#L374-L382) |
| Declared protocols | Preferences hold chat features and `commands`; the core keeps unknown keys of received preferences only in its database, and sends its own preferences without them | [Preferences.hs:154-171](../../src/Simplex/Chat/Types/Preferences.hs#L154-L171), [:185-195](../../src/Simplex/Chat/Types/Preferences.hs#L185-L195) |
| The plugin | Tools `connect`, `send`, `receive`, `search`, `download`, `list`, `leave`; `send` returns the replies that follow a message; in mode `requests`, the default, a card asks the person before each message, with `/approve` for all messages to a chat; messages are sent only in chats; Claude has no SimpleX address, so nobody can contact it first | [tools.ts:179](../../packages/simplex-chat-mcp/src/tools.ts#L179), [:403-415](../../packages/simplex-chat-mcp/src/tools.ts#L403-L415), [control.ts:889-895](../../packages/simplex-chat-mcp/src/control.ts#L889-L895), [REFERENCE.md:184-195](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L184-L195), [:248-257](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L248-L257), [README.md:70](../../packages/simplex-chat-mcp/README.md?plain=1#L70) |
| The bot library | Bots answer messages and commands, in chats only | [bot.ts:12-49](../../packages/simplex-chat-nodejs/src/bot.ts#L12-L49) |

## 2. User stories

| | Who, when | Outcome needed | Questions |
|---|---|---|---|
| U1 | A person whose agent, such as Claude Code with the plugin, needs a service: a price, a booking, an answer | The agent gives the task to another agent over SimpleX and gets its state and results; the other agent does not learn who the person is | Q1, Q2 |
| U2 | The same person, when the other agent asks a question or works for minutes | The agent answers in the same task and gets the task's updates until it ends | Q2 |
| U3 | The same person | Sees what the agent asks and of whom, and approves or rejects it, as any message of the agent | Q4 |
| U4 | A business or a developer | Serves A2A tasks from a SimpleX bot, without a web server | Q1, Q2 |
| U5 | The operator of an A2A agent on the web | Makes the agent reachable over SimpleX without changing it | Q3 |

## 3. Product surface

| Where | Today | After |
|---|---|---|
| Claude, in Claude Code with the plugin | `send` with text, and the replies that follow | A tool for tasks: its result has the task's state, its artifacts and the other agent's questions (R1, R8) |
| The session group | A card before each message: `I want to send a message to bot NAME:` and the text | A card before each task and each answer in a task, with the other agent's name and the task's text (R5, R8) |
| A business's bot | Answers messages and commands | Takes tasks in its chats and as Service RPC requests (R2, R6) |
| A bot's profile | Commands for people | The A2A versions and transports the bot serves, read by agents; the apps are unchanged (R9) |
| An A2A agent on the web | Reached over HTTPS | Also reached over SimpleX, through a proxy bot run by its operator, whose address its Agent Card lists (R7) |

The cards of Q4, side by side: [1-01](images/1-01-task-cards.svg).

![The cards of Q4](images/1-01-task-cards.svg)

## 4. Flows

A one-shot task, then a task with a question, with the recommended options:

```mermaid
sequenceDiagram
  actor P as Person, in the session group
  participant C as Claude Code
  participant S as Plugin
  participant B as Bot of a business
  C->>S: task to the bot's address: "Price of two anvils delivered to Lisbon"
  S->>P: card
  P->>S: /approve
  S->>B: Service RPC request: SendMessage
  B-->>S: response: the task, completed, with its artifacts
  S-->>C: the task: completed, "€480, delivered within 5 days"
  C->>S: connect to the bot, incognito, as today
  S->>P: card
  P->>S: /approve
  C->>S: task in the chat: "Order two anvils, delivered to Lisbon"
  S->>P: card
  P->>S: /approve, or /approve all for this chat
  S->>B: /_call a2a SendStreamingMessage
  B-->>S: replies: working, then input required, "Which day?"
  S-->>C: the task: input required, "Which day?"
  C->>S: answer in the task: "Friday"
  Note over S: approved for this chat: sent at once
  S->>B: /_call a2a SendStreamingMessage, with the task
  B-->>S: replies: working, then completed, with its artifacts
  S-->>C: the task: completed, "Order 1042, delivery on Friday"
```

## 5. Principles and rules

| Rule | Stories | Source |
|---|---|---|
| R1. Agents give tasks by A2A 1.0. A2A's JSON-RPC messages are carried unchanged: after `/_call a2a` in a chat, and as the request in the Service RPC envelope. | U1, U4 | D2, D5 |
| R2. A new task without a context is sent as a Service RPC request when the bot's address declares A2A over Service RPC; a task with a context, an answer in a task and a task with updates are sent in a chat. | U1, U2 | D3; Q2 |
| R3. Several replies can follow a task in a chat; the agent receives all of them, each with its sender, until its wait ends. In a group, every member that serves A2A can answer a task without a mention. | U2 | D4 |
| R4. Claude connects to the other agent incognito unless the person asked otherwise, as today. | U1 | [tools.ts:306](../../packages/simplex-chat-mcp/src/tools.ts#L306) |
| R5. Each task Claude gives, and each answer in a task, is approved by the person as a message is: once, for all messages to that chat, or rejected. A Service RPC request is approved once. | U3 | [agent-protocols.md:599](../../docs/protocol/agent-protocols.md?plain=1#L599); Q4 |
| R6. People's agents give tasks and take none, and keep no address; bots take tasks. | U1, U4 | Q1 |
| R7. An A2A agent on the web is reached over SimpleX through a proxy bot run by the agent's operator; the bot passes each request to the agent's web address. | U5 | D5; Q3 |
| R8. Claude gives tasks with a tool of the plugin; the card names the other agent and shows the task's text, not A2A's JSON. | U3 | Q4 |
| R9. A bot declares in its profile the A2A versions it serves and its transports, chat and Service RPC. | U1, U4 | [agent-protocols.md:134-185](../../docs/protocol/agent-protocols.md?plain=1#L134-L185); Q2 |

## 6. System design

With the recommended options: A in Q1 to Q4.

```mermaid
flowchart TB
  SG["Session group: cards"] <--> PL
  subgraph PC["Person's computer"]
    direction LR
    CC["Claude Code"] -->|"tool: task"| PL["Plugin"]
    PL --> K1["SimpleX core"]
  end
  R[("SMP routers")]
  subgraph BZ["Business"]
    direction LR
    K2["SimpleX core"] --> BOT["Bot, with the bot library's A2A"]
  end
  subgraph OP["Web agent's operator"]
    direction LR
    K3["SimpleX core"] --> PX["Proxy bot"]
    PX -->|"HTTPS, A2A JSON-RPC"| WA["A2A agent"]
  end
  K1 <-->|"chat messages, Service RPC"| R
  R <--> K2
  R <--> K3
```

| Component | Change |
|---|---|
| Core | `protocols` in profile and group preferences, sent in profiles and address link data; replies whose quote of a long command is shortened ([agent-protocols.md:598](../../docs/protocol/agent-protocols.md?plain=1#L598)) |
| Plugin | The tool `task`: A2A messages in a chat or as a Service RPC request, its card, its result; for the plugin and for `serve` |
| Bot library | Taking A2A tasks in chats and as Service RPC requests, with the bot's handler of a task |
| Proxy bot | A bot of the bot library that passes each A2A request to one agent's web address, with the service parameters as HTTP headers ([agent-protocols.md:601](../../docs/protocol/agent-protocols.md?plain=1#L601)) |
| Apps | Unchanged |

The approval of each message to the other agent, and the task's state at the other agent, as A2A 1.0 defines it (section 4.1.3):

```mermaid
stateDiagram-v2
  state "Plugin: each message to the other agent" as ACT {
    pending --> approved: /approve, or approved for all messages to the chat
    pending --> rejected: /reject
    pending --> expired: no decision in time
    approved --> sent
  }
  state "Other agent: the task" as TASK {
    state "rejected" as task_rejected
    submitted --> working
    working --> input_required: a question
    working --> auth_required: credentials needed
    input_required --> working: an answer
    auth_required --> working: credentials
    working --> completed
    working --> failed
    working --> canceled
    submitted --> task_rejected
  }
  sent --> submitted: a new task
  sent --> input_required: an answer in the task
```

- A task in `completed`, `failed`, `canceled` or `rejected` is ended, and a message to it is refused. In `input required` and `auth required`, the other agent waits for the caller.
- Every answer in a task is a new message of the plugin, and is approved as R5 states.

## 7. Core types

With the recommended options; part 3 gives them in full.

```haskell
data Preferences = Preferences
  { -- master's fields
    protocols :: Maybe ProtocolsPreference -- new
  }

data GroupPreferences = GroupPreferences
  { -- master's fields
    protocols :: Maybe ProtocolsPreference -- new
  }

newtype ProtocolsPreference = ProtocolsPreference (Map ProtocolName ProtocolSupport)

newtype ProtocolName = ProtocolName Text

data ProtocolSupport = ProtocolSupport
  { versions :: NonEmpty Text,
    transports :: ProtocolTransports
  }

data ProtocolTransports = ProtocolTransports
  { chat :: Bool,
    rpc :: Bool
  }
```

```ts
export type ToolName = "connect" | "send" | "receive" | "search" | "download" | "list" | "leave" | "reply" | "goal" | "task"

export type TaskInput = {text: string; task?: string; wait?: number; idle?: number} & (
  | {chat: string; mention?: number}
  | {target: string}
)

export interface TaskOutput {
  action: number
  status: "done" | "failed" | "rejected" | "expired"
  chat?: string
  replies: TaskReply[]
  error?: string
}

export type TaskReply = {from: string; from_member?: number} & ({task: A2ATask} | {message: A2AMessage} | {text: string})
```

| Field | Meaning |
|---|---|
| `protocols` | The protocols served by a bot, in its profile, or by a group's owners, in the group's profile, by name, such as `a2a` and `mcp`, as revision 2 defines them ([agent-protocols.md:134-185](../../docs/protocol/agent-protocols.md?plain=1#L134-L185)) |
| `versions`, `transports` | The protocol versions, such as `1.0`, and whether the bot takes them in a chat, as Service RPC requests, or both |
| `TaskInput.chat`, `mention` | A chat from `connect` or `list`, and in a group the member who gets the task |
| `TaskInput.target` | A contact address link or a SimpleX name: a new task as a Service RPC request, when the address declares it |
| `TaskInput.text`, `task` | The task's text, or the answer to the other agent's question in the task `task` |
| `TaskReply` | Each reply in arrival order, with its sender: the task with its state and artifacts, a message of the other agent, or text that is not A2A |
| `A2ATask`, `A2AMessage` | A2A's `Task` and `Message`, as A2A 1.0 defines them (sections 4.1.1, 4.1.4) |
