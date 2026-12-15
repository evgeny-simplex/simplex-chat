// Reads the generated chats through the core, as the apps read them, and fails on what the core cannot decode: the
// chat list, the last 100 items of every chat, every group's members and link, and the user's address. A failure is an
// error of the database layer (ConversionFailed, an exception of the database, a bad item) or an item whose content
// the core read as invalid JSON; other errors, such as a group without a link, are listed.
// Usage: node decode-check.mjs <CLI port> <user id>

import { ChatClient } from "./chat-ws.mjs";

const [port, userId] = process.argv.slice(2);
const c = await new ChatClient("generated user", Number(port)).open();
const decode = /ConversionFailed|dBException|badChatItem|UnexpectedNull|invalidJSON|couldn't parse/;
const failures = new Map();
const others = new Map();
let commands = 0;
let items = 0;
let invalid = 0;

async function read(cmd) {
  commands += 1;
  const resp = await c.cmd(cmd, { allowError: true });
  if (resp.type === "chatCmdError" || resp.type === "chatError") {
    const text = JSON.stringify(resp.chatError ?? resp);
    const kind = cmd.replace(/[#@*]\d+/g, "N") + ": " + text.replace(/\d+/g, "N").slice(0, 400);
    const counts = decode.test(text) ? failures : others;
    counts.set(kind, (counts.get(kind) ?? 0) + 1);
    return null;
  }
  return resp;
}

function countItems(list) {
  for (const ci of list ?? []) {
    items += 1;
    if (ci.content?.type === "invalidJSON") invalid += 1;
  }
}

const list = await read(`/_get chats ${userId} pcc=on count=10000`);
const chats = list?.chats ?? [];
for (const chat of chats) countItems(chat.chatItems);
for (const { chatInfo } of chats) {
  let ref = null;
  if (chatInfo.type === "direct") ref = `@${chatInfo.contact.contactId}`;
  if (chatInfo.type === "group") ref = `#${chatInfo.groupInfo.groupId}`;
  if (chatInfo.type === "local") ref = `*${chatInfo.noteFolder.noteFolderId}`;
  if (!ref) continue;
  const page = await read(`/_get chat ${ref} count=100`);
  countItems(page?.chat?.chatItems);
  if (chatInfo.type === "group") {
    await read(`/_members ${ref}`);
    await read(`/_get link ${ref}`);
  }
}
await read(`/_show_address ${userId}`);
c.close();

console.log(`decode check: ${chats.length} chats, ${commands} commands, ${items} items, ${invalid} items of invalid content`);
for (const [kind, n] of others) console.log(`  other error, ${n}: ${kind}`);
for (const [kind, n] of failures) console.log(`  DECODE FAILURE, ${n}: ${kind}`);
if (failures.size > 0 || invalid > 0 || chats.length === 0) process.exit(1);
