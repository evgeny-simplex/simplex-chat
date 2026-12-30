# The OK after each acknowledgement

## Problem

The core acknowledges each received message with `ackMessageAsync` and an empty correlation ID
(`ackMsg`, src/Simplex/Chat/Library/Subscriber.hs:1893).
The agent runs the acknowledgement as a command and sends `OK` with the command's correlation ID
(simplexmq `runCommandProcessing`, Agent.hs:2103).
Among the commands that end with `OK` (`LET`, `ACK`, `DEL`), only `ACK` has an empty correlation ID in the core.

For this `OK`, `processAgentMessage` (Subscriber.hs:150-168) reads the lock entity,
takes the entity lock, and reads the user and the connection entity with the group keys.
`updateConnStatus` changes nothing for `OK` (`agentMsgConnStatus`, :178-185).
Each handler of `OK` does nothing for an empty correlation ID:

| Connection | Handler |
|---|---|
| contact connection without a contact | :544-546 |
| contact | :749-751 |
| group member | :1258-1260 |
| contact address | `_ -> pure ()`, :1514 |

## Change

`processAgentMessage "" _ OK = pure ()`, before the clause that reads the entity.

```mermaid
sequenceDiagram
  participant A as agent
  participant C as core
  A->>C: MSG
  C->>C: entity lock, user, entity, the message processed
  C->>A: ackMessageAsync, correlation ID ""
  A->>A: ACK sent to the server
  A->>C: OK, correlation ID ""
  Note over C: before: entity lock, user, entity read, nothing done<br>after: nothing done
```

## Effects

- An `OK` of an acknowledgement whose connection is deleted before it arrives:
  before, the core reported `SEConnectionNotFound` (`getChatLockEntity`, Store/Connections.hs:57); after, nothing.
- The `OK` takes no entity lock, so the next event of the same entity does not wait for it.
- The member key that `mkGroupInfoKeys` writes when a group has none (Store/Shared.hs:780-782)
  is written already when the core reads the entity for the `MSG` that the `OK` follows.

## Tests

- The suites of direct and group messages, which acknowledge each message.
- A/B of allocation against master, with the method of the costs page.
