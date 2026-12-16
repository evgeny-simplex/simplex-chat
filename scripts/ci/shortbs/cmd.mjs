// Sends commands to a CLI's WebSocket API, one after another, and prints each response's type.
// Usage: node cmd.mjs <port> <command>...

import { ChatClient } from "./chat-ws.mjs";

const [port, ...cmds] = process.argv.slice(2);
const c = await new ChatClient("cli", Number(port)).open();
for (const cmd of cmds) {
  const started = Date.now();
  const resp = await c.cmd(cmd, { allowError: true });
  const n = resp.chats?.length ?? resp.chat?.chatItems?.length ?? "";
  console.log(`${cmd.slice(0, 100)} -> ${resp.type} ${n} in ${Date.now() - started} ms`);
}
c.close();
