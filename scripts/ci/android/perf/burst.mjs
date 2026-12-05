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
for (let i = 1; i <= n; i++) {
  const sender = senders[i % senders.length];
  await peers.cmd(`/_user ${state.peers.users[sender]}`);
  const msg = i % every === 0 && i !== n
    ? { filePath: "image-01.jpg", msgContent: { type: "image", text: `burst ${i}`, image: preview } }
    : { msgContent: { type: "text", text: `burst ${i} from ${sender}: the trail is open again after the storm` } };
  await peers.cmd(`/_send #${state.peers.groups[state.big][sender]} json ${JSON.stringify([msg])}`);
}
console.log(`sent ${n} messages in ${Date.now() - started} ms`);
peers.close();
