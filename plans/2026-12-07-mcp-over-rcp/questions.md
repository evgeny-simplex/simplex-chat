# MCP over SMP remote control: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Q1, Q2 and Q3 are principles; Q4 is what people see in the MCP client. With Q2 B, Q3 and Q4 apply to the app as the host.

Decided: MCP clients and servers on different devices are connected by SimpleX remote control over SMP (D1).

## Q1. How the two ends talk

Today: remote control connects the two devices directly, within one local network ([Discovery.hs:54-62](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/src/Simplex/RemoteControl/Discovery.hs#L54-L62), [:80-101](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/src/Simplex/RemoteControl/Discovery.hs#L80-L101)). SimpleX calls are set up by chat messages through SMP routers, and then use WebRTC, directly or through a relay ([Protocol.hs:1196-1199](../../src/Simplex/Chat/Protocol.hs#L1196-L1199), [strings.xml:1486-1487](../../apps/multiplatform/common/src/commonMain/moko-resources/base/strings.xml#L1486-L1487)). In [agent-protocols.md](../../docs/protocol/agent-protocols.md?plain=1#L230-L258), MCP messages between profiles are chat messages after `/_call mcp`. An SMP message is at most 16,384 bytes ([Transport.hs:155-156](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/src/Simplex/Messaging/Transport.hs#L155-L156)).

```mermaid
flowchart TB
  subgraph A["A. A pairing in the core"]
    direction LR
    A1["Client device: core"] <-->|"every MCP message, through SMP routers"| A2["Server device: core"]
  end
  subgraph B["B. Direct, set up by SMP"]
    direction LR
    B1["Client device"] -.->|"setup, through SMP routers"| B2["Server device"]
    B1 <-->|"MCP messages, direct"| B2
  end
  subgraph C["C. Two profiles as contacts"]
    direction LR
    C1["Client device: profile"] <-->|"chat messages with /_call mcp, through SMP routers"| C2["Server device: profile"]
  end
  A ~~~ B
  B ~~~ C
```

| Option | What people get |
|---|---|
| A. A pairing in the core: every MCP message is sent through SMP routers, over the pairing's SMP connection. | Works from any network, without an open port; neither device sees the other's IP address. A large result is sent as several SMP messages. A new core API for pairings and their messages ([1-people.md, section 7](1-people.md#7-core-types)). |
| B. SMP routers only to set up the connection, then a direct link between the devices, as calls set up WebRTC. | Faster for large results. Needs a direct path between the devices, or a relay; on a direct path each device sees the other's IP address, as in calls without the relay. The direct link is built beside the setup through SMP. |
| C. No core change: two profiles as contacts, and MCP messages as chat messages with `/_call mcp`. | Only `@simplex-chat/mcp` changes. A message is at most 15,602 bytes ([agent-protocols.md:256-258](../../docs/protocol/agent-protocols.md?plain=1#L256-L258)). Each call and each result is stored as a chat item of the two profiles ([agent-protocols.md:254](../../docs/protocol/agent-protocols.md?plain=1#L254)). |

Recommendation: A.

## Q2. What MCP over remote control connects

Today: with remote control, the desktop app uses the profiles of the mobile app ([xrcp.md:19](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/protocol/xrcp.md?plain=1#L19), [Remote.hs:142-164](../../src/Simplex/Chat/Remote.hs#L142-L164)). The plugin's MCP servers serve their own machine only ([REFERENCE.md:461](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L461), [:918](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L918)). In [agent-protocols.md](../../docs/protocol/agent-protocols.md), agents call the bots of other profiles through chats and Service RPC.

```mermaid
flowchart TB
  subgraph A["A. Client and server of one person"]
    direction LR
    A1["Laptop: Claude Code"] <-->|"SMP routers"| A2["Home computer: an MCP server"]
  end
  subgraph B["B. Agent and the person's app"]
    direction LR
    B1["Computer: the agent"] <-->|"SMP routers"| B2["Phone: the SimpleX app, its profiles and chats"]
  end
  A ~~~ B
```

| Option | What people get |
|---|---|
| A. An MCP client and an MCP server, on two devices of one person: any client that runs the servers of its machine, and any server that runs by a command or at a local address. Mockup [1-01](images/1-01-what-connects.svg), left. | Claude Code on a laptop uses an MCP server of a home computer, or Claude Code on a server uses one of the laptop. The SimpleX apps take no part; each device is set up in a terminal. The person's SimpleX chats are reachable only through an MCP server of them on the host, such as `serve` ([serve.ts:119-128](../../packages/simplex-chat-mcp/src/serve.ts#L119-L128)). |
| B. An agent and the person's SimpleX app: the app on a phone or a desktop is the host, and offers its profiles and chats to the agent's device as MCP tools, as it offers them to a desktop today. Mockup [1-01](images/1-01-what-connects.svg), right. | The agent reads and sends as the person, in the profiles and chats the person allows; which ones, and with which permissions, is a separate decision. Today a host sends its events to its controller only, and has one controller at a time ([Controller.hs:1826-1837](../../src/Simplex/Chat/Controller.hs#L1826-L1837), [Remote.hs:452-461](../../src/Simplex/Chat/Remote.hs#L452-L461)): the app keeps working beside the agent only after a change there. The core gets an MCP server of chats, and the apps get pairing screens on every platform. |

Recommendation: A. With A, any MCP client is connected with any MCP server through SMP routers. The app can become a host of the same pairings later, with an MCP server of its own.

## Q3. What a paired MCP client may do on the host

Today: a controller runs every command of the host's chat API, except starting and stopping the chat, storage, network settings and remote control itself ([Controller.hs:750-789](../../src/Simplex/Chat/Controller.hs#L750-L789)). Claude Code asks before each MCP tool call, unless an allow rule or its mode allows it ([REFERENCE.md:89](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L89), [:193](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L193)). The plugin's agents ask in the SimpleX app before they connect, send, download or leave ([REFERENCE.md:184-195](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L184-L195), [approval.png](../../packages/simplex-chat-mcp/images/approval.png)).

```mermaid
sequenceDiagram
  actor P as Person
  participant C as MCP client
  participant H as Host
  participant S as MCP server
  C->>P: Claude Code's prompt, unless an allow rule allows the tool
  P->>C: allow
  C->>H: tools/call, through SMP routers
  alt A
    H->>S: tools/call
  else B
    H->>P: a card in the SimpleX app
    P->>H: /approve
    H->>S: tools/call
  end
  S->>H: result
  H->>C: result, through SMP routers
```

| Option | What people get |
|---|---|
| A. Every tool of the host's server, whenever both devices run. The MCP client's own prompts apply, as for a server of its machine. Mockup [1-02](images/1-02-who-allows-calls.svg), left. | Nothing to approve on the host after the pairing. The person allows or refuses calls in the MCP client, as for its local servers. The host gives whoever uses the paired client device all its tools. |
| B. The host asks the person before each call, in the SimpleX app, as the plugin's agents ask before their actions. Mockup [1-02](images/1-02-who-allows-calls.svg), right. | Each call waits for a tap in the app, and waits while the phone is offline. The host gets a control chat, which the person joins with a link, as `serve` has ([REFERENCE.md:49-105](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L49-L105)). |

Recommendation: A. A paired client uses the host as a client uses a server of its machine, and as a confirmed controller uses its host today.

## Q4. How the host's tools appear in the MCP client

Today: Claude Code names an MCP tool `mcp__SERVER__TOOL`, and a server or a tool is named in an allow rule ([REFERENCE.md:89](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L89), [:169](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L169)); the plugin's tools are `mcp__plugin_simplex_simplex__…` ([REFERENCE.md:500](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L500)). Two tools of the plugin, `mcp_tools` and `mcp_call`, are planned for the MCP tools of bots in chats ([agent-protocols.md:599](../../docs/protocol/agent-protocols.md?plain=1#L599)).

| | A | B |
|---|---|---|
| Claude calls | `mcp__home__read_file` | `mcp__plugin_simplex_simplex__mcp_call`, with `{"server": "home", "tool": "read_file", …}` |
| An allow rule | `mcp__home__read_file`, or `mcp__home` for all its tools | `mcp__plugin_simplex_simplex__mcp_call`, for every paired server |

| Option | What people get |
|---|---|
| A. As a server of its own: each paired server is one entry of the MCP client, such as `home`, with its tools. Mockup [1-03](images/1-03-tools-in-the-client.svg), left. | Claude sees the tools as those of a local server. Each tool is named in prompts and allow rules. Any MCP client that runs the servers of its machine works, with or without the SimpleX plugin. One entry per paired server, added at its pairing. |
| B. Through two tools of the SimpleX plugin: `mcp_tools` lists the tools of a paired server, and `mcp_call` calls one. Mockup [1-03](images/1-03-tools-in-the-client.svg), right. | Nothing to add per pairing. Claude learns the tools only by calling `mcp_tools`. Claude Code asks about `mcp_call` and matches allow rules against it, with the tool in its input. Only Claude Code with the SimpleX plugin. |

Recommendation: A.
