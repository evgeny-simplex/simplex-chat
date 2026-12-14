// Seeds the chats of the measurement through the WebSocket API of two CLI clients: "phone", whose database the app
// gets, and "peers", one client with a user for each contact. The phone gets 40 contacts with a few messages each,
// three small groups and the group Hiking with 1,200 messages from six members: texts of every length, some with
// markdown or a link preview, replies, photos and voice messages, the files received through the XFTP server.
// The chats end read, except a few last messages.
// Usage: node seed.mjs <phone port> <peers port> <media dir> <phone files dir> <state .json>

import fs from "node:fs";
import path from "node:path";
import { ChatClient, random, sleep, itemsOf } from "./chat-ws.mjs";

const [phonePort, peersPort, mediaDir, phoneFilesDir, stateFile] = process.argv.slice(2);
const rnd = random(20261205);
const pick = (xs) => xs[Math.floor(rnd() * xs.length)];
const chance = (p) => rnd() < p;

const NAMES = ["Alice", "Bob", "Carol", "Dave", "Erin", "Frank", "Grace", "Heidi", "Ivan", "Judy", "Mallory", "Niaj", "Olivia", "Peggy", "Rupert", "Sybil", "Trent", "Victor", "Walter", "Xavier", "Yvonne", "Zara", "Aaron", "Bella", "Caleb", "Diana", "Ethan", "Fiona", "George", "Hannah", "Isaac", "Julia", "Kevin", "Laura", "Marcus", "Nora", "Oscar", "Paula", "Quentin", "Rosa"];
const SURNAMES = ["Brown", "Smith", "Jones", "Taylor", "Wilson", "Evans", "Thomas", "Roberts", "Walker", "Wright"];
const PHONE = "Sam";
const BIG = "Hiking";
const GROUPS = [
  { name: "Books", owner: "Frank", members: ["Grace", "Heidi"], messages: 40 },
  { name: "Atlas", owner: PHONE, members: ["Ivan", "Judy", "Mallory"], messages: 60 },
  { name: "Neighbours", owner: "Olivia", members: ["Peggy", "Rupert"], messages: 30 },
  { name: BIG, owner: "Alice", members: ["Bob", "Carol", "Dave", "Erin"], messages: 1200, weights: { Alice: 26, Bob: 20, Carol: 16, Dave: 14, Erin: 12, [PHONE]: 12 } },
];

const WORDS = "the a to and of in on for with at from about we you they it this that see meet trail lake summit tomorrow weekend photos map coffee train early late rain sun snow route boots water lunch camp bridge forest valley ridge path weather forecast group plan time start back home good great nice really maybe sure thanks ok yes no".split(" ");
const EMOJI = ["🙂", "😂", "👍", "🏔️", "🌧️", "☀️", "🎒", "❤️", "🙏", "🔥"];
const LINKS = ["https://simplex.chat", "https://simplex.chat/docs/guide/readme.html", "https://github.com/simplex-chat/simplex-chat", "https://en.wikipedia.org/wiki/Hiking"];

function sentence(words) {
  const ws = Array.from({ length: words }, () => pick(WORDS));
  ws[0] = ws[0][0].toUpperCase() + ws[0].slice(1);
  return ws.join(" ") + pick([".", ".", "!", "?"]);
}

function text() {
  const r = rnd();
  let t;
  if (r < 0.5) t = sentence(2 + Math.floor(rnd() * 8));
  else if (r < 0.85) t = Array.from({ length: 2 + Math.floor(rnd() * 4) }, () => sentence(6 + Math.floor(rnd() * 10))).join(" ");
  else t = Array.from({ length: 3 + Math.floor(rnd() * 4) }, () => Array.from({ length: 3 + Math.floor(rnd() * 4) }, () => sentence(8 + Math.floor(rnd() * 12))).join(" ")).join("\n\n");
  if (chance(0.15)) t += " " + pick(EMOJI);
  if (chance(0.06)) t = t.replace(/(\w+)/, "*$1*");
  if (chance(0.04)) t = t.replace(/ (\w+) /, " _$1_ ");
  if (chance(0.03)) t += " `" + pick(WORDS) + "-" + Math.floor(rnd() * 100) + "`";
  if (chance(0.04)) t += " " + pick(LINKS);
  // a reply carries the quoted text, and a message with both stays within the core's encoded size limit
  return t.slice(0, 2500);
}

const avatars = fs.readdirSync(path.join(mediaDir, "avatars")).sort().map((f) => fs.readFileSync(path.join(mediaDir, "avatars", f), "utf8").trim());
const images = fs.readdirSync(path.join(mediaDir, "files")).filter((f) => f.endsWith(".jpg")).sort().map((f) => ({ file: f, preview: fs.readFileSync(path.join(mediaDir, "files", f.replace(/\.jpg$/, ".txt")), "utf8").trim() }));
const voices = fs.readFileSync(path.join(mediaDir, "files", "voice.txt"), "utf8").trim().split("\n").map((l) => { const [file, secs] = l.split(" "); return { file, secs: Number(secs) }; });

function content(kind) {
  switch (kind) {
    case "image": {
      const im = pick(images);
      return { filePath: im.file, msgContent: { type: "image", text: chance(0.3) ? sentence(3 + Math.floor(rnd() * 6)) : "", image: im.preview } };
    }
    case "voice": {
      const v = pick(voices);
      return { filePath: v.file, msgContent: { type: "voice", text: "", duration: v.secs } };
    }
    case "link": {
      const uri = pick(LINKS);
      return { msgContent: { type: "link", text: sentence(4 + Math.floor(rnd() * 6)) + " " + uri, preview: { uri, title: sentence(4).replace(/[.!?]$/, ""), description: sentence(12), image: pick(images).preview } } };
    }
    default:
      return { msgContent: { type: "text", text: text() } };
  }
}

function kind(big) {
  const r = rnd();
  if (r < (big ? 0.13 : 0.06)) return "image";
  if (r < (big ? 0.19 : 0.08)) return "voice";
  if (r < (big ? 0.22 : 0.1)) return "link";
  return "text";
}

const phone = await new ChatClient("phone", phonePort).open();
const peers = await new ChatClient("peers", peersPort).open();
const started = Date.now();
const log = (s) => console.log(`${((Date.now() - started) / 1000).toFixed(1).padStart(6)} s  ${s}`);

const phoneUser = (await phone.cmd("/u")).user;
await phone.cmd(`/_profile ${phoneUser.userId} ${JSON.stringify({ displayName: PHONE, fullName: "Sam Lee", image: avatars[0] })}`);
await phone.cmd("/_files_encrypt on");
// as a user does in onboarding; otherwise the app shows the conditions in What's new at every start
const operators = (await phone.cmd("/_operators")).conditions;
const enabledOperators = operators.serverOperators.filter((o) => o.enabled).map((o) => o.operatorId);
if (enabledOperators.length > 0) await phone.cmd(`/_accept_conditions ${operators.currentConditions.conditionsId} ${enabledOperators.join(",")}`);

// The core runs a command of a user only while that user is active (checkSameUser in Library/Internal.hs), so each
// command of the peers client is sent as a user, made active first.
let activePeer;
async function asPeer(uid, cmd) {
  if (activePeer !== uid) {
    await peers.cmd(`/_user ${uid}`);
    activePeer = uid;
  }
  return peers.cmd(cmd);
}

// users of the peers client: the first one exists, created by --user-display-name; a new user becomes active
const users = {};
const first = (await peers.cmd("/u")).user;
users[NAMES[0]] = activePeer = first.userId;
for (const [i, name] of NAMES.entries()) {
  const profile = { displayName: name, fullName: `${name} ${SURNAMES[i % SURNAMES.length]}`, ...(i % 5 !== 3 ? { image: avatars[(i + 1) % avatars.length] } : {}) };
  if (i === 0) await asPeer(first.userId, `/_profile ${first.userId} ${JSON.stringify(profile)}`);
  else users[name] = activePeer = (await peers.cmd(`/_create user ${JSON.stringify({ profile, pastTimestamp: false })}`)).user.userId;
}
log(`${NAMES.length} peer users`);

// contacts: phone.contacts[name] is the phone's contact of a peer, peerContacts[name][other] a peer's contact
const phoneContacts = {};
const peerContacts = Object.fromEntries(NAMES.map((n) => [n, {}]));
const isConnected = (user, name) => (e) => e.type === "contactConnected" && e.user.userId === user && e.contact.profile.displayName === name;

async function connectBatch(pairs) {
  const fromPhone = phone.events.length;
  const fromPeers = peers.events.length;
  for (const [a, b] of pairs) {
    const inv = a === PHONE ? await phone.cmd(`/_connect ${phoneUser.userId}`) : await asPeer(users[a], `/_connect ${users[a]}`);
    await asPeer(users[b], `/_connect ${users[b]} ${inv.connLinkInvitation.connFullLink}`);
  }
  for (const [a, b] of pairs) {
    if (a === PHONE) {
      const [e] = await phone.waitEvents(isConnected(phoneUser.userId, b), 1, 120_000, fromPhone, `${b} connected`);
      phoneContacts[b] = e.contact.contactId;
      const [p] = await peers.waitEvents(isConnected(users[b], PHONE), 1, 120_000, fromPeers, `${PHONE} connected to ${b}`);
      peerContacts[b][PHONE] = p.contact.contactId;
    } else {
      const [e1] = await peers.waitEvents(isConnected(users[a], b), 1, 120_000, fromPeers, `${b} connected to ${a}`);
      const [e2] = await peers.waitEvents(isConnected(users[b], a), 1, 120_000, fromPeers, `${a} connected to ${b}`);
      peerContacts[a][b] = e1.contact.contactId;
      peerContacts[b][a] = e2.contact.contactId;
    }
  }
}

for (let i = 0; i < NAMES.length; i += 10) {
  await connectBatch(NAMES.slice(i, i + 10).map((n) => [PHONE, n]));
  log(`phone connected to ${Math.min(i + 10, NAMES.length)} contacts`);
}
const peerPairs = GROUPS.filter((g) => g.owner !== PHONE).flatMap((g) => g.members.map((m) => [g.owner, m]));
await connectBatch(peerPairs);
log(`${peerPairs.length} contacts between peers`);

// groups: groupIds[group][member] is the group's id in that member's database
const groupIds = {};
for (const g of GROUPS) {
  const ids = (groupIds[g.name] = {});
  const ownerCmd = (cmd) => (g.owner === PHONE ? phone.cmd(cmd) : asPeer(users[g.owner], cmd));
  const ownerUid = g.owner === PHONE ? phoneUser.userId : users[g.owner];
  const profile = { displayName: g.name, fullName: "", image: avatars[(g.messages % 40) + 4], groupPreferences: { history: { enable: "on" } } };
  ids[g.owner] = (await ownerCmd(`/_group ${ownerUid} ${JSON.stringify(profile)}`)).groupInfo.groupId;
  const invitees = g.owner === PHONE ? g.members : [PHONE, ...g.members];
  const fromPhone = phone.events.length;
  const fromPeers = peers.events.length;
  for (const m of invitees) {
    const contactId = g.owner === PHONE ? phoneContacts[m] : peerContacts[g.owner][m];
    await ownerCmd(`/_add #${ids[g.owner]} ${contactId} member`);
  }
  for (const m of invitees) {
    const client = m === PHONE ? phone : peers;
    const uid = m === PHONE ? phoneUser.userId : users[m];
    const [inv] = await client.waitEvents((e) => e.type === "receivedGroupInvitation" && e.user.userId === uid && e.groupInfo.groupProfile.displayName === g.name, 1, 120_000, m === PHONE ? fromPhone : fromPeers, `${m} invited to ${g.name}`);
    ids[m] = inv.groupInfo.groupId;
    if (m === PHONE) await phone.cmd(`/_join #${ids[m]}`);
    else await asPeer(uid, `/_join #${ids[m]}`);
  }
  // the phone as the owner sees each member join; as a member, it joins, then connects to each other member through
  // the owner's introductions
  const connections = g.owner === PHONE ? g.members.length : g.members.length + 1;
  await phone.waitEvents((e) => ["connectedToGroupMember", "userJoinedGroup", "joinedGroupMember"].includes(e.type) && e.groupInfo.groupId === ids[PHONE], connections, 300_000, fromPhone, `phone's connections in ${g.name}`);
  log(`group ${g.name}: ${JSON.stringify(ids)}`);
}
await sleep(10_000);

let expectedItems = 0;
let expectedFiles = 0;
const sentIds = {};

async function send(sender, chat, msg) {
  let resp;
  if (sender === PHONE) {
    const ref = chat.group ? `#${groupIds[chat.group][PHONE]}` : `@${phoneContacts[chat.contact]}`;
    resp = await phone.cmd(`/_send ${ref} json ${JSON.stringify([msg])}`);
  } else {
    const ref = chat.group ? `#${groupIds[chat.group][sender]}` : `@${peerContacts[sender][PHONE]}`;
    resp = await asPeer(users[sender], `/_send ${ref} json ${JSON.stringify([msg])}`);
    expectedItems += 1;
    if (msg.filePath) expectedFiles += 1;
  }
  // replies quote texts only: a quoted photo carries its preview, which with a long text exceeds the message size limit
  const key = `${sender}/${chat.group || chat.contact}`;
  if (msg.msgContent.type === "text") (sentIds[key] ||= []).push(resp.chatItems[0].chatItem.meta.itemId);
}

function withReply(sender, chat, msg) {
  const own = sentIds[`${sender}/${chat.group || chat.contact}`];
  if (own && own.length > 3 && chance(0.08)) msg.quotedItemId = own[own.length - 1 - Math.floor(rnd() * Math.min(own.length, 30))];
  return msg;
}

async function direct(name, count, kinds) {
  for (let i = 0; i < count; i++) {
    const sender = i % 2 === 0 || chance(0.3) ? name : PHONE;
    await send(sender, { contact: name }, withReply(sender, { contact: name }, content(kinds ? kind(false) : "text")));
  }
}

function weighted(weights) {
  const total = Object.values(weights).reduce((a, b) => a + b, 0);
  let r = rnd() * total;
  for (const [k, w] of Object.entries(weights)) if ((r -= w) < 0) return k;
  return Object.keys(weights)[0];
}

async function groupMessages(g, count) {
  const weights = g.weights || Object.fromEntries([g.owner, ...g.members, ...(g.owner === PHONE ? [] : [PHONE])].map((m) => [m, 1]));
  for (let i = 0; i < count; i++) {
    const sender = weighted(weights);
    await send(sender, { group: g.name }, withReply(sender, { group: g.name }, content(kind(g.name === BIG))));
    if (i % 200 === 199) log(`${g.name}: ${i + 1} messages`);
  }
}

for (const [i, name] of NAMES.entries()) await direct(name, 2 + ((i * 7) % 11), i % 4 === 0);
log(`direct messages sent`);
for (const g of GROUPS) await groupMessages(g, g.messages);
log(`group messages sent: the phone expects ${expectedItems} items and ${expectedFiles} files`);

const received = (e) => e.type === "newChatItems" ? itemsOf(e).filter((ci) => ["directRcv", "groupRcv"].includes(ci.chatItem.chatDir.type)).length : 0;
const countReceived = () => phone.events.reduce((n, e) => n + received(e), 0);
const countFiles = () => phone.events.filter((e) => e.type === "rcvFileComplete").length;
const deadline = Date.now() + 20 * 60_000;
while (countReceived() < expectedItems || countFiles() < expectedFiles) {
  if (Date.now() > deadline) throw new Error(`the phone received ${countReceived()} of ${expectedItems} items and ${countFiles()} of ${expectedFiles} files`);
  await sleep(2000);
}
log(`the phone received ${countReceived()} items and ${countFiles()} files`);

// everything read, then a few new messages left unread
await phone.cmd(`/_read user ${phoneUser.userId}`);
const tailFrom = expectedItems;
for (const name of ["Zara", "Bob", "Kevin", "Grace", "Oscar"]) await direct(name, 1 + (name.length % 2), false);
for (const g of GROUPS.filter((g) => g.name === "Books")) await groupMessages(g, 3);
for (const g of GROUPS.filter((g) => g.name === BIG)) await groupMessages({ ...g, weights: { Alice: 1, Bob: 1, Carol: 1 } }, 12);
while (countReceived() < expectedItems || countFiles() < expectedFiles) {
  if (Date.now() > deadline) throw new Error(`the phone received ${countReceived()} of ${expectedItems} items and ${countFiles()} of ${expectedFiles} files`);
  await sleep(2000);
}
log(`unread: ${expectedItems - tailFrom} items`);

const chats = await phone.cmd(`/_get chats ${phoneUser.userId} pcc=on`);
const state = {
  phone: { userId: phoneUser.userId, contacts: phoneContacts, groups: Object.fromEntries(GROUPS.map((g) => [g.name, groupIds[g.name][PHONE]])) },
  peers: { users, groups: groupIds },
  big: BIG,
  counts: { chats: chats.chats.length, received: countReceived(), files: countFiles(), sent: Object.values(sentIds).reduce((n, ids) => n + ids.length, 0) },
};
fs.writeFileSync(stateFile, JSON.stringify(state, null, 2));
log(`state: ${JSON.stringify(state.counts)}`);
phone.close();
peers.close();
