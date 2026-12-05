// A client of the CLI's WebSocket API (apps/simplex-chat/Server.hs): commands with their responses, and the events.

export class ChatClient {
  constructor(name, port) {
    this.name = name;
    this.port = port;
    this.corrId = 0;
    this.pending = new Map();
    this.events = [];
    this.waiters = [];
  }

  async open() {
    const deadline = Date.now() + 60_000;
    for (;;) {
      try {
        await this.connect();
        return this;
      } catch (e) {
        if (Date.now() > deadline) throw new Error(`${this.name}: no WebSocket on port ${this.port}: ${e}`);
        await sleep(500);
      }
    }
  }

  connect() {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(`ws://127.0.0.1:${this.port}`);
      ws.onopen = () => {
        this.ws = ws;
        ws.onmessage = (m) => this.received(JSON.parse(m.data));
        ws.onclose = () => {
          for (const { reject } of this.pending.values()) reject(new Error(`${this.name}: connection closed`));
        };
        resolve();
      };
      ws.onerror = (e) => reject(e.message || "error");
    });
  }

  received(msg) {
    if (msg.corrId !== undefined && msg.corrId !== null) {
      const p = this.pending.get(msg.corrId);
      if (p) {
        this.pending.delete(msg.corrId);
        p.resolve(msg.resp);
      }
      return;
    }
    const event = msg.resp;
    this.events.push(event);
    this.waiters = this.waiters.filter((w) => !w.check());
  }

  async cmd(cmd, { allowError = false } = {}) {
    const corrId = String(++this.corrId);
    const resp = await new Promise((resolve, reject) => {
      this.pending.set(corrId, { resolve, reject });
      this.ws.send(JSON.stringify({ corrId, cmd }));
    });
    if (!allowError && (resp.type === "chatCmdError" || resp.type === "chatError")) {
      throw new Error(`${this.name}: ${cmd.slice(0, 200)}: ${JSON.stringify(resp).slice(0, 1000)}`);
    }
    return resp;
  }

  // Waits until the events since `from` include `count` that match, and returns them.
  waitEvents(pred, count, ms, from = 0, what = "events") {
    return new Promise((resolve, reject) => {
      const check = () => {
        const found = this.events.slice(from).filter(pred);
        if (found.length >= count) {
          clearTimeout(timer);
          resolve(found);
          return true;
        }
        return false;
      };
      const timer = setTimeout(() => {
        this.waiters = this.waiters.filter((w) => w.check !== check);
        const found = this.events.slice(from).filter(pred).length;
        reject(new Error(`${this.name}: ${found} of ${count} ${what} after ${ms / 1000} s`));
      }, ms);
      if (!check()) this.waiters.push({ check });
    });
  }

  close() {
    this.ws.close();
  }
}

export function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

// mulberry32: the same chats on every run
export function random(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

export function itemsOf(event) {
  return event.chatItems || (event.chatItem ? [event.chatItem] : []);
}
