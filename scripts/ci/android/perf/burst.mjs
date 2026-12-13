// Sends a burst of messages to the big group from three of its members, as fast as the peers' client takes them;
// every <count / photos>-th message is a photo.
// Usage: node burst.mjs <peers port> <state .json> <count> <photos>

import fs from "node:fs";
import path from "node:path";
import { ChatClient } from "./chat-ws.mjs";

const [port, stateFile, count, photos] = process.argv.slice(2);
const state = JSON.parse(fs.readFileSync(stateFile, "utf8"));
const senders = ["Alice", "Bob", "Carol"];
const n = Number(count);
const every = Math.floor(n / Math.max(1, Number(photos)));
const mediaDir = path.join(path.dirname(stateFile), "..", "media", "files");
const preview = fs.readFileSync(path.join(mediaDir, "image-01.txt"), "utf8").trim();

const peers = await new ChatClient("peers", port).open();
const started = Date.now();
const times = [];
for (let i = 1; i <= n; i++) {
  const sender = senders[i % senders.length];
  const t0 = Date.now();
  await peers.cmd(`/_user ${state.peers.users[sender]}`);
  const t1 = Date.now();
  const msg = i % every === 0 && i !== n
    ? { filePath: "image-01.jpg", msgContent: { type: "image", text: `burst ${i}`, image: preview } }
    : { msgContent: { type: "text", text: `burst ${i} from ${sender}: the trail is open again after the storm` } };
  await peers.cmd(`/_send #${state.peers.groups[state.big][sender]} json ${JSON.stringify([msg])}`);
  times.push({ i, sender, kind: msg.filePath ? "image" : "text", user: t1 - t0, send: Date.now() - t1 });
}
console.log(`sent ${n} messages in ${Date.now() - started} ms`);
const stat = (k) => {
  const xs = times.map((t) => t[k]).sort((a, b) => a - b);
  return `median ${xs[Math.floor(xs.length / 2)]} ms, max ${xs[xs.length - 1]} ms, total ${xs.reduce((a, b) => a + b, 0)} ms`;
};
console.log(`/_user: ${stat("user")}; /_send: ${stat("send")}`);
if (process.env.BURST_TIMES) {
  const lines = ["i,sender,kind,user_ms,send_ms", ...times.map((t) => [t.i, t.sender, t.kind, t.user, t.send].join(","))];
  fs.writeFileSync(process.env.BURST_TIMES, lines.join("\n") + "\n");
}
peers.close();
