# MCP over SMP remote control

Part 1 of the plan, for people. Decisions: [2-decisions.md](2-decisions.md). Open questions: [questions.md](questions.md).

A rule with a question in its source is a proposal until that question is answered: it states the recommended option.

Words:
- *MCP client*: a program with a model that calls tools, such as Claude Code. *MCP server*: a program that offers tools.
- *Remote control*: SimpleX's protocol XRCP. Two devices are paired by it: a *controller*, which sends commands, and a *host*, which has the data and runs them. Today the desktop app is a controller, and the mobile app a host.
- *Pairing*: the record of a controller and a host that confirmed each other.

Paths: core `src/Simplex/Chat/`; plugin `packages/simplex-chat-mcp/`; XRCP in simplexmq at the commit of `cabal.project`, [58b9ad474](https://github.com/simplex-chat/simplexmq/tree/58b9ad474a6c49d2a7537d5bc4373567363feafe).

## 1. Problem

An MCP client uses the MCP servers of its own machine: a command it starts, or an address on 127.0.0.1. A server on another device needs an address that the client reaches over the network. With SimpleX remote control, two devices are paired by a QR code, but within one local network, through a port that the desktop opens, and for the commands of the SimpleX app only. The owner put MCP over SMP remote control on the roadmap (D1).

```mermaid
flowchart LR
  subgraph RC["Remote control today"]
    DA["Desktop app: controller"] -->|"commands over TLS, one local network, a port open on the desktop"| MA["Mobile app: host"]
  end
  subgraph MCP["MCP today"]
    CC["Claude Code"] -->|"stdio"| PS["plugin server"]
    CC -->|"HTTP on 127.0.0.1"| SV["serve"]
  end
```

| What | Today | Code |
|---|---|---|
| MCP servers of Claude Code | The plugin's server runs as a command of Claude Code, over stdio; `serve` listens on 127.0.0.1 with a token; the plugin's service listens on a Unix socket | [.mcp.json](../../packages/simplex-chat-mcp/.mcp.json), [src/http.ts:44](../../packages/simplex-chat-mcp/src/http.ts#L44), [src/socket.ts:20-50](../../packages/simplex-chat-mcp/src/socket.ts#L20-L50), [REFERENCE.md:461](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L461), [:918](../../packages/simplex-chat-mcp/REFERENCE.md?plain=1#L918) |
| MCP with bots of other profiles | `/_call mcp` in a chat, or Service RPC to a contact address; a message is at most 15,602 bytes | [agent-protocols.md:48-54](../../docs/protocol/agent-protocols.md?plain=1#L48-L54), [:256-258](../../docs/protocol/agent-protocols.md?plain=1#L256-L258) |
| Roles | The controller sends commands; the host has the data and runs them | [xrcp.md:23-28](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/protocol/xrcp.md?plain=1#L23-L28) |
| Pairing | The controller shows an `xrcp:/` link as a QR code; the host scans it; both show a session code; the host confirms. A known controller connects without the code, unless "Verify connections" is on; it is off by default | [Invitation.hs:58-78](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/src/Simplex/RemoteControl/Invitation.hs#L58-L78), [xrcp.md:122-130](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/protocol/xrcp.md?plain=1#L122-L130), [ConnectDesktopView.swift:374](../../apps/ios/Shared/Views/RemoteAccess/ConnectDesktopView.swift#L374), [SettingsView.swift:148](../../apps/ios/Shared/Views/UserSettings/SettingsView.swift#L148) |
| Network | The controller listens on a port of its local address, and the host connects to it; later sessions are announced by multicast on the local network; the desktop app asks to open the port in a firewall | [Discovery.hs:44-62](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/src/Simplex/RemoteControl/Discovery.hs#L44-L62), [:80-101](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/src/Simplex/RemoteControl/Discovery.hs#L80-L101), [ConnectMobileView.kt:515-520](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/remote/ConnectMobileView.kt#L515-L520) |
| Session | HTTP/2 inside TLS, the host as the HTTP server: commands of the chat API, polled events, attached files | [Remote/Protocol.hs:62-76](../../src/Simplex/Chat/Remote/Protocol.hs#L62-L76), [Remote/RevHTTP.hs:17-26](../../src/Simplex/Chat/Remote/RevHTTP.hs#L17-L26) |
| The host during a session | Its core sends events to the controller only; one controller at a time; the iOS app asks to stay open | [Controller.hs:1826-1837](../../src/Simplex/Chat/Controller.hs#L1826-L1837), [Remote.hs:452-461](../../src/Simplex/Chat/Remote.hs#L452-L461), [ConnectDesktopView.swift:302](../../apps/ios/Shared/Views/RemoteAccess/ConnectDesktopView.swift#L302) |
| Paired devices | "Linked mobiles" on the desktop, "Linked desktops" on the mobile; each removes a device | [ConnectMobileView.kt:93-148](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/remote/ConnectMobileView.kt#L93-L148), [ConnectDesktopView.swift:360-371](../../apps/ios/Shared/Views/RemoteAccess/ConnectDesktopView.swift#L360-L371), [chat_schema.sql:684-709](../../src/Simplex/Chat/Store/SQLite/Migrations/chat_schema.sql#L684-L709) |

## 2. User stories

| | Who, when | Outcome needed | Q2 |
|---|---|---|---|
| U1 | A person whose MCP client runs on one device, such as Claude Code on a laptop or a server | Uses the tools of an MCP server on another of their devices, from any network | A |
| U2 | A person whose agent runs on a computer | The agent uses the person's SimpleX app on their phone as an MCP server of its profiles and chats | B |
| U3 | A person with two devices | Pairs them once, with a QR code or a link, and confirms it on the device of the MCP server | A, B |
| U4 | A person | Sees the paired devices on each device, and removes one | A, B |

## 3. Product surface

| Where | Today | After |
|---|---|---|
| The network between the devices | One local network and a port open on the desktop | SMP routers, from any network (R1, Q1) |
| Pairing | The desktop app shows a QR code; the mobile app scans it | The device of the MCP client shows a QR code and a link; the device of the server takes it (R2); in a terminal or in the apps: Q2 |
| Paired devices | "Linked mobiles", "Linked desktops" | A list on each device (R4); in a terminal or in the apps: Q2 |
| What a paired client may do | — | Q3 |
| The server's tools in the MCP client | Servers of the same machine | Q4 |

Questions Q2 to Q4, side by side: [1-01](images/1-01-what-connects.svg) what connects, [1-02](images/1-02-who-allows-calls.svg) who allows calls, [1-03](images/1-03-tools-in-the-client.svg) the tools in the MCP client.

## 4. Flows

Pairing and a tool call with Q1 A, the same with Q2 A and B:

```mermaid
sequenceDiagram
  actor P as Person
  participant C as Controller: device of the MCP client
  participant R as SMP routers
  participant H as Host: device of the MCP server
  P->>C: pair a new device
  C-->>P: QR code and link
  P->>H: the QR code or the link
  H->>R: connect to the controller's queue
  R->>C: the host's connection
  C-->>P: session code
  H-->>P: session code
  P->>H: confirm: the codes match
  H->>R: confirmation
  R->>C: confirmation
  Note over C,H: paired, later connections need neither the link nor the code (R3)
  C->>R: MCP request
  R->>H: MCP request
  H->>R: MCP response and notifications
  R->>C: MCP response and notifications
```

## 5. Principles and rules

| Rule | Stories | Source |
|---|---|---|
| R1. MCP messages between the two devices are sent through SMP routers, end to end encrypted. Each device connects to routers only: neither needs an open port, a public address or the other's local network. | U1, U2 | D1; Q1 |
| R2. The device of the MCP client is the controller, and the device of the MCP server the host. The controller shows the invitation as a QR code and a link; the host takes it; both show a session code; the host completes the pairing after the person confirms that the codes match. | U3 | D1; [xrcp.md:25-28](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/protocol/xrcp.md?plain=1#L25-L28), [:57](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/protocol/xrcp.md?plain=1#L57), [:124-128](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/protocol/xrcp.md?plain=1#L124-L128) |
| R3. A paired controller and host connect again without a link. The code is compared again only when the person turned on the check of every connection, as "Verify connections" does today. | U3 | D1; [xrcp.md:128-130](https://github.com/simplex-chat/simplexmq/blob/58b9ad474a6c49d2a7537d5bc4373567363feafe/protocol/xrcp.md?plain=1#L128-L130) |
| R4. Each device lists its paired devices and removes one. A removed device needs a new pairing. | U4 | D1; [2023-09-12-remote-profile.md:128-131](../../docs/rfcs/2023-09-12-remote-profile.md?plain=1#L128-L131) |
| R5. A paired MCP client uses every tool of the host's server whenever both devices run; the client's own prompts apply, as for a server of its machine. | U1, U2 | Q3 |
| R6. Each paired server is a server of its own in the MCP client, with its own tools. | U1, U2 | Q4 |
| R7. The link of the desktop app to the mobile app stays as it is. | — | D1 |

## 6. System design

With the recommended options: A in Q1 to Q4. The core of each device keeps the pairing as an SMP connection, and passes MCP messages between that connection and `@simplex-chat/mcp`. The package connects them to the MCP client on one device and to the MCP server on the other.

```mermaid
flowchart TB
  subgraph D1["Controller: client device"]
    direction LR
    CL["MCP client, such as Claude Code"] -->|"MCP over stdio"| E1["@simplex-chat/mcp, controller end"]
    E1 -->|"pairing API, MCP messages"| K1["SimpleX core"]
  end
  R[("SMP routers")]
  subgraph D2["Host: server device"]
    direction LR
    K2["SimpleX core"] -->|"MCP messages"| E2["@simplex-chat/mcp, host end"]
    E2 -->|"MCP over stdio, or HTTP on 127.0.0.1"| SV["MCP server"]
  end
  K1 <-->|"SMP connection, end to end encrypted"| R
  R <-->|"SMP connection"| K2
```

The state of a pairing, on each device:

```mermaid
stateDiagram-v2
  state "Controller" as CTRL {
    c1: Connecting
    c2: PendingConfirmation, code shown
    c3: Confirmed
    [*] --> c1: invitation shown
    c1 --> c2: the host connected
    c2 --> c3: the host confirmed
    c3 --> [*]: removed on either device
  }
  state "Host" as HOST {
    h1: Connecting
    h2: PendingConfirmation, code shown
    h3: Confirmed
    [*] --> h1: invitation taken
    h1 --> h2: connected
    h2 --> h3: the person confirmed the code
    h3 --> [*]: removed on either device
  }
```

| Component | Change |
|---|---|
| Core | Pairings over SMP connections: the invitation, its acceptance, the session code, the confirmation, the list, the removal, and MCP messages in both directions, outside chats |
| Protocol | A document of remote control over SMP: pairing, confirmation and the messages of a pairing |
| `@simplex-chat/mcp` | On the controller, an MCP server for the client that forwards each message to the host; on the host, the forwarding to the local server, started by a command or reached at a local address |
| Apps | Unchanged; with Q2 B, the app's core is the host, and the apps get pairing screens |

## 7. Core types

With Q1 A and Q2 A, as declarations; part 3 gives them in full. The name of this device is the one that `SetLocalDeviceName` sets ([Controller.hs:694](../../src/Simplex/Chat/Controller.hs#L694)).

```haskell
data RemotePairing = RemotePairing
  { remotePairingId :: RemotePairingId,
    role :: RemoteRole,
    deviceName :: Text,
    state :: RemotePairingState
  }

data RemoteRole = RRController | RRHost

data RemotePairingState
  = RPSConnecting
  | RPSPendingConfirmation {sessionCode :: Text}
  | RPSConfirmed

APINewRemotePairing {userId :: UserId}
APIAcceptRemotePairing {userId :: UserId, invitation :: CreatedLinkInvitation}
APIConfirmRemotePairing {remotePairingId :: RemotePairingId, sessionCode :: Text}
APIListRemotePairings {userId :: UserId}
APIDeleteRemotePairing {remotePairingId :: RemotePairingId}
APISendRemoteMessage {remotePairingId :: RemotePairingId, message :: J.Value}

CRRemotePairingInvitation {remotePairing :: RemotePairing, invitation :: CreatedLinkInvitation}
CEvtRemotePairingUpdated {remotePairing :: RemotePairing}
CEvtRemoteMessage {remotePairingId :: RemotePairingId, message :: J.Value}
```

`deviceName` is the name of the other device; `message` is one MCP message, a JSON-RPC object. Only the host sends `APIConfirmRemotePairing`.
