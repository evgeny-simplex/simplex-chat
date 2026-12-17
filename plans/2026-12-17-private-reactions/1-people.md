# Private reactions in channels

## 1. Problem

When a subscriber reacts to a post in a channel, the relay sends the subscriber's profile and name
to every other subscriber.
The channel documents state that a subscriber cannot identify other subscribers.

## 2. User stories

- U1. A subscriber reacts to a post. Other subscribers see the count of the reaction grow,
  and receive neither the subscriber's name nor profile.
- U2. An owner opens the list of who reacted to a post, and sees the members who reacted.
- U3. A subscriber long-presses a reaction count. The app shows no list of members.
- U4. A subscriber removes a reaction. The count drops for every member that received the reaction (Q3).
- U5. A subscriber uses a released app. The app shows the subscriber's own reactions,
  and does not show reactions of others that the relay sends after its update (Q2).
- U6. Members of groups without relays, and members of chats with admins, react as before.

## 3. Product surface

- Channel chat: reaction counts under posts.
- The list of who reacted: a long press on a reaction count, on iOS, Android and desktop.

![Owner and subscriber views of one post](images/1-01-reaction-counts.svg)

## 4. Flows

A subscriber reacts.

```mermaid
sequenceDiagram
  participant C as Subscriber cath
  participant R as Relay
  participant A as Owner
  participant D as Subscriber dan
  C->>R: x.msg.react
  R->>A: forwarded with cath's member ID and name
  R->>D: forwarded as the channel
  A->>A: count + 1, cath in the list
  D->>D: count + 1
```

## 5. Principles and rules

- R1 (U1). The relay forwards a reaction to members other than owners as the channel:
  without the sender's member ID, name, profile and signature.
- R2 (U2). The relay forwards a reaction to owners with the sender, as before,
  with the sender's profile for an owner that has not received it.
- R3 (U1, U4). A member counts each reaction forwarded as the channel:
  an added reaction adds one to its count, and a removed one subtracts one (Q3).
- R4 (U2, U3). In channels, the apps show the list of who reacted to owners only.
- R5 (U6). Reactions in groups without relays and in chats with admins are unchanged.
- R6 (U5). The relay forwards reactions as the channel to members of every app version (Q2).
- R7 (U1). A member accepts a reaction forwarded as the channel only in a channel, and only from its relay.

## 6. System design

```mermaid
flowchart LR
  S[Sender] -->|x.msg.react| T[Relay: reaction task]
  T --> J[Relay: delivery job with two bodies]
  J -->|body with senders| O[Owners]
  J -->|body without senders| M[Other members]
```

The relay builds both bodies from one batch of reactions and sends each member one of them, by the member's role.

Known limits:
- Reactions are anonymous to subscribers when every relay of the channel runs this version.
- History sent to a new subscriber has no reactions, so its counts of earlier posts start from the reactions after its join (Q3).

## 7. Core types

Unchanged types that cross components:

```haskell
data FwdSender = FwdMember MemberId ContactName | FwdChannel

data CIReactionCount = CIReactionCount {reaction :: MsgReaction, userReacted :: Bool, totalReacted :: Int}

data MemberReaction = MemberReaction {groupMember :: GroupMember, reactionTs :: UTCTime}
```

`FwdChannel` is used for reactions, as for posts sent as the channel.
`MemberReaction` lists only reactions with a known sender.
