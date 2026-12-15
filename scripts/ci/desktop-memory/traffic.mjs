// Sends the peers' messages that the app receives in state 3: in the group Live, the app's open chat, a message from
// Bob or Carol every <group period> seconds; to the app's user directly, a message from Bob every <direct period>
// seconds. Texts of one to several sentences; every 8th group message is a photo preview and every 12th a link with a
// preview, as received photos and links carry them. With <burst period>, also a burst of <burst count> group messages,
// sent in batches of 10, every <burst period> seconds from the middle of the first period. Stops after <minutes>. Its
// line "started at <ms since the epoch> ms" times the bursts.
// Usage: node traffic.mjs <peers port> <state .json> <minutes> <group period> <direct period> <preview .txt>
//          [<burst period> <burst count>]

import fs from "node:fs";
import { ChatClient, random, sleep } from "./chat-ws.mjs";

const [peersPort, stateFile, minutes, groupPeriod, directPeriod, previewFile, burstPeriod = "0", burstCount = "0"] = process.argv.slice(2);
const state = JSON.parse(fs.readFileSync(stateFile, "utf8"));
const preview = fs.readFileSync(previewFile, "utf8").trim();
const rnd = random(20261213);
const pick = (xs) => xs[Math.floor(rnd() * xs.length)];
const WORDS = "the a to and of in on for with at from about we you they it this that see meet release build server group message link file news update please check review coffee weekend travel music code privacy network relay channel admin question tomorrow photo thanks great".split(" ");

function sentence(words) {
  const ws = Array.from({ length: words }, () => pick(WORDS));
  ws[0] = ws[0][0].toUpperCase() + ws[0].slice(1);
  return ws.join(" ") + pick([".", ".", "!", "?"]);
}

function text() {
  const r = rnd();
  if (r < 0.5) return sentence(3 + Math.floor(rnd() * 8));
  if (r < 0.9) return Array.from({ length: 2 + Math.floor(rnd() * 4) }, () => sentence(6 + Math.floor(rnd() * 10))).join(" ");
  return Array.from({ length: 3 + Math.floor(rnd() * 3) }, () => sentence(10 + Math.floor(rnd() * 10))).join("\n\n");
}

function groupContent(n) {
  if (n % 8 === 0) return { msgContent: { type: "image", text: rnd() < 0.3 ? sentence(4) : "", image: preview } };
  if (n % 12 === 0) {
    const uri = `https://example.com/${n}`;
    return { msgContent: { type: "link", text: `${sentence(5)} ${uri}`, preview: { uri, title: sentence(4).replace(/[.!?]$/, ""), description: sentence(12), image: preview } } };
  }
  return { msgContent: { type: "text", text: text() } };
}

const peers = await new ChatClient("peers", peersPort).open();
let activePeer;
async function asPeer(name, cmd) {
  const uid = state.peers.users[name];
  if (activePeer !== uid) {
    await peers.cmd(`/_user ${uid}`);
    activePeer = uid;
  }
  return peers.cmd(cmd);
}

const started = Date.now();
console.log(`started at ${started} ms`);
const end = started + Number(minutes) * 60_000;
let nextGroup = started;
let nextDirect = started + (Number(directPeriod) * 1000) / 2;
let nextBurst = Number(burstPeriod) > 0 ? started + (Number(burstPeriod) * 1000) / 2 : Infinity;
let sentGroup = 0;
let sentDirect = 0;
let bursts = 0;
while (Date.now() < end) {
  const now = Date.now();
  if (now >= nextBurst) {
    bursts++;
    const burstStart = Date.now();
    for (let i = 0; i < Number(burstCount); i += 10) {
      const batch = Array.from({ length: Math.min(10, Number(burstCount) - i) }, () => groupContent(++sentGroup));
      const sender = sentGroup % 2 === 0 ? "Carol" : "Bob";
      await asPeer(sender, `/_send #${state.peers.groups[sender]} json ${JSON.stringify(batch)}`);
    }
    console.log(`burst ${bursts}: ${burstCount} messages from ${new Date(burstStart).toISOString()} in ${((Date.now() - burstStart) / 1000).toFixed(1)} s`);
    nextBurst += Number(burstPeriod) * 1000;
  }
  if (now >= nextGroup) {
    sentGroup++;
    const sender = sentGroup % 2 === 0 ? "Carol" : "Bob";
    await asPeer(sender, `/_send #${state.peers.groups[sender]} json ${JSON.stringify([groupContent(sentGroup)])}`);
    nextGroup += Number(groupPeriod) * 1000;
  }
  if (now >= nextDirect) {
    sentDirect++;
    await asPeer("Bob", `/_send @${state.peers.contacts.Bob.alice} json ${JSON.stringify([{ msgContent: { type: "text", text: text() } }])}`);
    nextDirect += Number(directPeriod) * 1000;
  }
  await sleep(Math.max(0, Math.min(nextGroup, nextDirect, nextBurst, end) - Date.now()));
}
console.log(`sent ${sentGroup} group and ${sentDirect} direct messages in ${((Date.now() - started) / 1000).toFixed(0)} s`);
peers.close();
