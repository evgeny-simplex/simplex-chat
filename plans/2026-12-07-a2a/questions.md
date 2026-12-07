# A2A over SimpleX: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Q1, Q2 and Q3 are principles: who gives tasks to whom, over what, and who runs the proxy; Q4 is what the person sees. Each is answered on its own.

Decided: agents talk to agents over SimpleX by A2A (D1), as revision 2 of the agent protocols specifies (D2), with Service RPC for one-shot tasks (D3), every reply received with its sender (D4), and a proxy to A2A agents on the web (D5).

## Q1. Which agents give tasks, and which take them

Today: Claude with the plugin connects to bots, people, groups and channels and sends them messages; it has no SimpleX address, so nobody can contact it first ([README.md:70](../../packages/simplex-chat-mcp/README.md?plain=1#L70), [REFERENCE.md:14-17](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L14-L17)). In revision 2, A2A calls in the plugin, A2A for bots in the bot library and a proxy bot are planned ([agent-protocols.md:596-601](../../docs/protocol/agent-protocols.md?plain=1#L596-L601)).

```mermaid
flowchart TB
  subgraph A["A. People's agents give tasks; bots take them"]
    direction LR
    A1["Claude Code with the plugin"] -->|"tasks"| A2["Bot of a business"]
    A1 -->|"tasks"| A3["Proxy bot of an agent on the web"]
  end
  subgraph B["B. Agents also take tasks"]
    direction LR
    B1["Claude Code with the plugin"] -->|"tasks"| B2["Bot of a business"]
    B3["Another person's agent"] -->|"tasks, at the plugin's address"| B1
  end
  A ~~~ B
```

| Option | What people get |
|---|---|
| A. People's agents give tasks; bots take them: bots of the bot library, and proxy bots (Q3). | Claude reaches the services that take A2A tasks. Nobody can give Claude a task, as today nobody can contact it first. The plugin and the bot library change. |
| B. People's agents also take tasks: the plugin gets an address, and other people's agents give Claude tasks there; the person approves each task in the session group before Claude reads it. | Other agents can ask the person's agent; each task waits for the person. Claude reads tasks written by strangers. The plugin gets an address, a card for incoming tasks, and A2A's serving side, planned in revision 2 for bots only. |

Recommendation: A.

## Q2. Over SMP or chat

Today: both are in revision 2: A2A messages after `/_call a2a` in a chat ([agent-protocols.md:230-258](../../docs/protocol/agent-protocols.md?plain=1#L230-L258), [:462-498](../../docs/protocol/agent-protocols.md?plain=1#L462-L498)), and Service RPC for a new task without a context, finished within 180 seconds ([:500-507](../../docs/protocol/agent-protocols.md?plain=1#L500-L507)). The core has Service RPC: one request to a contact address and one response, after which the connection is deleted ([Commands.hs:1575-1580](../../src/Simplex/Chat/Library/Commands.hs#L1575-L1580), simplexmq [Agent.hs:1855-1870](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/src/Simplex/Messaging/Agent.hs#L1855-L1870)). A chat message is at most 15,602 bytes, a Service RPC request or response about 10,000 bytes of JSON ([agent-protocols.md:256-258](../../docs/protocol/agent-protocols.md?plain=1#L256-L258), [:287](../../docs/protocol/agent-protocols.md?plain=1#L287)). A protocol cannot be declared in a profile yet ([Preferences.hs:185-195](../../src/Simplex/Chat/Types/Preferences.hs#L185-L195)).

```mermaid
flowchart TB
  subgraph A["A. Both, as revision 2"]
    direction LR
    A1["Claude"] -->|"a new task: Service RPC, one request, one response"| A2["Bot"]
    A1 <-->|"tasks with a context, answers, updates: a chat"| A2
  end
  subgraph B["B. Chat only"]
    direction LR
    B1["Claude"] <-->|"every task: a chat"| B2["Bot"]
  end
  subgraph C["C. Service RPC only"]
    direction LR
    C1["Claude"] -->|"every task: one request, one response"| C2["Bot"]
  end
  subgraph D["D. A new SMP connection"]
    direction LR
    D1["Claude"] <-->|"A2A messages, not chat messages"| D2["Bot"]
  end
  A ~~~ B
  B ~~~ C
  C ~~~ D
```

| Option | What people get | Core change |
|---|---|---|
| A. Both, as revision 2 and D3: a new task without a context as a Service RPC request; a task with a context, an answer in a task and a task with updates in a chat. | A one-shot task, such as a price, needs no connection and leaves no contact, and the other agent cannot link it to the person's other tasks. The context of a longer task is kept in a chat. | Bots declare A2A and its transports in their profiles, so the plugin knows before it sends ([agent-protocols.md:134-185](../../docs/protocol/agent-protocols.md?plain=1#L134-L185)); a long command is quoted shortened in replies ([:598](../../docs/protocol/agent-protocols.md?plain=1#L598)). |
| B. Chat only: every task in a chat. | A one-shot task is sent only after a connection is made, and a contact is left until Claude leaves the chat. The other agent can link the tasks given in one chat; an incognito chat has its own random profile ([agent-protocols.md:587](../../docs/protocol/agent-protocols.md?plain=1#L587)). | A long command is quoted shortened in replies. |
| C. Service RPC only: every task one request and one response. | No connection, no contact, and no task linked to another. A task with a question, with updates, longer than 3 minutes or larger than about 10 KB cannot be given. A bot that takes no Service RPC requests drops them, and Claude learns it only when its wait ends, 30 seconds by default ([agent-protocols.md:284](../../docs/protocol/agent-protocols.md?plain=1#L284)). | None. |
| D. A new SMP connection for A2A, outside chats: two agents connect once and exchange A2A messages that are not chat messages. | As the chat of A, but the person sees the messages in no app. A second kind of connection beside contacts, with its own list and removal. | A new kind of connection and its API, like the pairing proposed in the plan of MCP over SMP remote control. |

Recommendation: A.

## Q3. Who runs the proxy to A2A agents on the web

Today: an A2A agent on the web takes tasks over HTTPS at the addresses listed in its Agent Card; A2A leaves the discovery of agents to curated catalogues (A2A 1.0, sections 4.4.6 and 8.2). In revision 2, an Agent Card can list a SimpleX address, and a proxy bot is planned that passes each request to an agent's web address ([agent-protocols.md:459](../../docs/protocol/agent-protocols.md?plain=1#L459), [:511](../../docs/protocol/agent-protocols.md?plain=1#L511), [:601](../../docs/protocol/agent-protocols.md?plain=1#L601)).

```mermaid
flowchart TB
  subgraph A["A. The agent's operator"]
    direction LR
    A1["Claude"] -->|"SimpleX"| A2["Proxy bot of the operator"] -->|"HTTPS"| A3["The operator's agent"]
  end
  subgraph B["B. SimpleX Chat's proxy"]
    direction LR
    B1["Claude"] -->|"SimpleX: the task and the agent's web address"| B2["Public proxy bot of SimpleX Chat"] -->|"HTTPS"| B3["Any public A2A agent"]
  end
  subgraph C["C. No proxy"]
    direction LR
    C1["Claude"] -->|"SimpleX"| C2["Agents that take A2A on SimpleX"]
  end
  A ~~~ B
  B ~~~ C
```

| Option | What people get |
|---|---|
| A. The agent's operator runs the proxy bot beside the agent, and lists its address in the agent's Agent Card. | An agent is reached over SimpleX once its operator runs the bot; the agent itself is unchanged. The operator sees the tasks, as over HTTPS, and nobody else does. |
| B. SimpleX Chat runs one public proxy bot for every public A2A agent: each task names the agent's web address, and the bot calls it. | Every public A2A agent is reached at once, and sees the bot's network address, not the person's. The bot's operator sees the text of every task and the agent it is for. Each task needs a field for the agent's web address, beyond revision 2. |
| C. No proxy: only agents that take A2A on SimpleX. | Nothing between Claude and the other agent; few agents at first. |

Recommendation: A.

## Q4. What the person sees and approves when Claude gives a task

Today: Claude can already send A2A's JSON after `/_call a2a` with `send`, in a chat it connected; the card shows the text as code, and the bot's replies return in the result of `send` ([tools.ts:316-331](../../packages/simplex-chat-mcp/src/tools.ts#L316-L331), [:403-415](../../packages/simplex-chat-mcp/src/tools.ts#L403-L415), [control.ts:889-895](../../packages/simplex-chat-mcp/src/control.ts#L889-L895)). The plugin sends no Service RPC requests.

![The cards of A and B](images/1-01-task-cards.svg)

| Option | What people get |
|---|---|
| A. A tool for tasks: Claude names the other agent, the text, and the task it continues; the plugin writes A2A's messages, sends them in the chat or as a Service RPC request (Q2), and returns the task's state, artifacts and questions. The card names the other agent and shows the task's text. Mockup [1-01](images/1-01-task-cards.svg), left. | The person reads what Claude asks, as on a message's card; `/approve` for all messages to a chat also covers its tasks. Claude writes no protocol messages. Claude has one more tool. |
| B. No change: Claude writes A2A's JSON itself and sends it with `send` after `/_call a2a`. Mockup [1-01](images/1-01-task-cards.svg), right. | The person reads JSON on the card. Claude's mistakes in the protocol are sent to the other agent. Tasks are sent only in chats, as the plugin sends no Service RPC requests. |

Recommendation: A.
