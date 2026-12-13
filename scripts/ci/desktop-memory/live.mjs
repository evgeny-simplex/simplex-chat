// Connects the generated user, through a CLI on its databases, with two users of another CLI, Bob and Carol, on the
// local SMP server: a contact with each, a contact between them, and the group Live, owned by Bob, with all three.
// The app later receives their messages in these chats (traffic.mjs). The operators' conditions are accepted, as a
// user does in onboarding.
// Usage: node live.mjs <alice port> <peers port> <state .json>

import fs from "node:fs";
import { ChatClient } from "./chat-ws.mjs";

const [alicePort, peersPort, stateFile] = process.argv.slice(2);
const GROUP = "Live";

const alice = await new ChatClient("alice", alicePort).open();
const peers = await new ChatClient("peers", peersPort).open();
const started = Date.now();
const log = (s) => console.log(`${((Date.now() - started) / 1000).toFixed(1).padStart(6)} s  ${s}`);

const aliceUser = (await alice.cmd("/u")).user;
const operators = (await alice.cmd("/_operators")).conditions;
const enabledOperators = operators.serverOperators.filter((o) => o.enabled).map((o) => o.operatorId);
if (enabledOperators.length > 0) await alice.cmd(`/_accept_conditions ${operators.currentConditions.conditionsId} ${enabledOperators.join(",")}`);
log(`alice: user ${aliceUser.userId}, conditions accepted for operators ${enabledOperators.join(",")}`);

// The core runs a command of a user only while that user is active, so each command of the peers client is sent as a
// user, made active first.
let activePeer;
async function asPeer(uid, cmd) {
  if (activePeer !== uid) {
    await peers.cmd(`/_user ${uid}`);
    activePeer = uid;
  }
  return peers.cmd(cmd);
}

const users = {};
users.Bob = activePeer = (await peers.cmd("/u")).user.userId;
users.Carol = activePeer = (await peers.cmd(`/_create user ${JSON.stringify({ profile: { displayName: "Carol", fullName: "Carol Jones" }, pastTimestamp: false })}`)).user.userId;

const isConnected = (user, name) => (e) => e.type === "contactConnected" && e.user.userId === user && e.contact.profile.displayName === name;
const aliceName = aliceUser.profile.displayName;
const aliceContacts = {};
const peerContacts = { Bob: {}, Carol: {} };

async function connect(a, b) {
  const fromAlice = alice.events.length;
  const fromPeers = peers.events.length;
  if (a === "alice") {
    const inv = await alice.cmd(`/_connect ${aliceUser.userId}`);
    await asPeer(users[b], `/_connect ${users[b]} ${inv.connLinkInvitation.connFullLink}`);
    const [e] = await alice.waitEvents(isConnected(aliceUser.userId, b), 1, 120_000, fromAlice, `${b} connected`);
    aliceContacts[b] = e.contact.contactId;
    const [p] = await peers.waitEvents(isConnected(users[b], aliceName), 1, 120_000, fromPeers, `alice connected to ${b}`);
    peerContacts[b].alice = p.contact.contactId;
  } else {
    const inv = await asPeer(users[a], `/_connect ${users[a]}`);
    await asPeer(users[b], `/_connect ${users[b]} ${inv.connLinkInvitation.connFullLink}`);
    const [e1] = await peers.waitEvents(isConnected(users[a], b), 1, 120_000, fromPeers, `${b} connected to ${a}`);
    const [e2] = await peers.waitEvents(isConnected(users[b], a), 1, 120_000, fromPeers, `${a} connected to ${b}`);
    peerContacts[a][b] = e1.contact.contactId;
    peerContacts[b][a] = e2.contact.contactId;
  }
  log(`${a} and ${b} connected`);
}

await connect("alice", "Bob");
await connect("alice", "Carol");
await connect("Bob", "Carol");

const groups = {};
const fromAlice = alice.events.length;
const fromPeers = peers.events.length;
groups.Bob = (await asPeer(users.Bob, `/_group ${users.Bob} ${JSON.stringify({ displayName: GROUP, fullName: "", groupPreferences: { history: { enable: "on" } } })}`)).groupInfo.groupId;
await asPeer(users.Bob, `/_add #${groups.Bob} ${peerContacts.Bob.alice} member`);
await asPeer(users.Bob, `/_add #${groups.Bob} ${peerContacts.Bob.Carol} member`);
const [aliceInv] = await alice.waitEvents((e) => e.type === "receivedGroupInvitation" && e.groupInfo.groupProfile.displayName === GROUP, 1, 120_000, fromAlice, "alice invited");
const aliceGroup = aliceInv.groupInfo.groupId;
await alice.cmd(`/_join #${aliceGroup}`);
const [carolInv] = await peers.waitEvents((e) => e.type === "receivedGroupInvitation" && e.user.userId === users.Carol && e.groupInfo.groupProfile.displayName === GROUP, 1, 120_000, fromPeers, "Carol invited");
groups.Carol = carolInv.groupInfo.groupId;
await asPeer(users.Carol, `/_join #${groups.Carol}`);
// alice joins through Bob, then connects to Carol through Bob's introduction, or Carol to alice
await alice.waitEvents((e) => ["connectedToGroupMember", "userJoinedGroup", "joinedGroupMember"].includes(e.type) && e.groupInfo.groupId === aliceGroup, 2, 300_000, fromAlice, "alice's connections in the group");
log(`group ${GROUP}: alice ${aliceGroup}, Bob ${groups.Bob}, Carol ${groups.Carol}`);

// the group's last item is the newest of all chats, so the group is the first row of the chat list
const fromWelcome = alice.events.length;
await asPeer(users.Bob, `/_send #${groups.Bob} json ${JSON.stringify([{ msgContent: { type: "text", text: "Welcome to the live group" } }])}`);
await alice.waitEvents((e) => e.type === "newChatItems" && e.chatItems.some((ci) => ci.chatInfo.type === "group" && ci.chatInfo.groupInfo.groupId === aliceGroup), 1, 120_000, fromWelcome, "the welcome message");
log("alice received the welcome message");

const state = {
  alice: { userId: aliceUser.userId, contacts: aliceContacts, group: aliceGroup },
  peers: { users, contacts: peerContacts, groups },
};
fs.writeFileSync(stateFile, JSON.stringify(state, null, 2));
log(`state: ${JSON.stringify(state)}`);
alice.close();
peers.close();
