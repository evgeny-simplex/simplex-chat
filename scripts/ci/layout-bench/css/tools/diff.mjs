import { readFileSync } from "node:fs";

const load = (p) => {
  const m = new Map();
  for (const line of readFileSync(p, "utf8").split("\n")) {
    if (!line.startsWith("{")) continue;
    const r = JSON.parse(line);
    m.set(r.id, r);
  }
  return m;
};
const [a, b, mode, filter] = process.argv.slice(2);
const ra = load(a), rb = load(b);
const re = filter ? new RegExp(filter) : null;
let same = 0;
const gained = [], lost = [], changed = [];
for (const [id, x] of ra) {
  const y = rb.get(id);
  if (!y) continue;
  if (re && !re.test(id)) continue;
  if (JSON.stringify(x.bad) === JSON.stringify(y.bad)) {
    same++;
    continue;
  }
  if (!x.pass && y.pass) gained.push(id);
  else if (x.pass && !y.pass) lost.push(id);
  else changed.push(id);
}
console.log(`same ${same}, gained ${gained.length}, lost ${lost.length}, changed failing ${changed.length}`);
if (mode === "gained") console.log(gained.join("\n"));
if (mode === "lost") console.log(lost.join("\n"));
if (mode === "changed") console.log(changed.join("\n"));
