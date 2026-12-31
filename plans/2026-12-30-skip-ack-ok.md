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

- The errors of the skipped reads are no longer reported for this `OK`
  (the subscriber loop sends them to the apps, `catchAllOwnErrors' eToView'`, Commands.hs:6658-6664):

  | Error | Source |
  |---|---|
  | `SEConnectionNotFound`, connection deleted before the `OK` | `getChatLockEntity`, Store/Connections.hs:57; `getConnection_`, :101 |
  | `CENoConnectionUser` | `processAgentMessage`, Subscriber.hs:158 |
  | `SEInternalError "referenced group member not found"`, membership gone (left, removed, group deleted) | `getGroupAndMember_`, Store/Connections.hs:150, :187-188 |
  | `SEInternalError "referenced contact not found"` | `getContactRec_`, Store/Connections.hs:117 |
  | `CRITICAL` alert for `SEDBBusyError` | `critical`, Subscriber.hs:194-198 |

- The subscriber loop handles one event at a time (`agentSubscriber`, Commands.hs:6649-6664),
  so before, the next event of any entity waited for these reads; after, it does not.
- The member key that `mkGroupInfoKeys` writes when a group has none (Store/Shared.hs:780-782)
  is written already when the core reads the entity for the `MSG` that the `OK` follows.

## Tests

- "OK of a message acknowledgement is not processed" (tests/ChatTests/Direct.hs):
  `processAgentMessage "" "nonexistent" OK` returns `Right ()`; on master, `SEConnectionNotFound`.
- The suites of direct and group messages, which acknowledge each message.
- A/B of allocation against master, with the method of the costs page.

## Results

- Reduced build 52843210622: the direct and group suites passed, 508 examples on SQLite and 500 on PostgreSQL.
- A/B on an x86-64 builder, CLI builds of master 55fd5cdf9d with and without the change,
  a group of 20 with delivery receipts and a direct pair, allocation per message from `+RTS -s`
  after subtracting an idle run of the same build; round 2:

  | Unit | Master | Change | CPU, one round |
  |---|---|---|---|
  | group message sent to 19 members, with its 19 receipts | 54.4 MiB | −4.0 MiB (−7.4%), 216 KiB per receipt | −7.0% |
  | group message received, with the receipt sent | 2.59 MiB | −247 KiB (−9.3%) | −4.2% |
  | direct message sent, with its receipt | 3.59 MiB | −110 KiB (−3.0%) | −1.4% |
  | direct message received | 2.64 MiB | −108 KiB (−4.0%) | −1.8% |

- Round 1 is not used for the group units: the idle run of master allocated 352 MiB against 9.7 MiB in every later one,
  as it caught up a backlog after the states were copied to the builder; the change's totals were equal in both rounds.
- CPU is from one round, with the builder's load not recorded.
- The direct pair typed a message every 0.15 s, less than the idle GC delay of the CLI (0.3 s).
