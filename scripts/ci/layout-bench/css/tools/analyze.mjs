import { readFileSync } from "node:fs";

const [fixturesPath, resultsPath, filter] = process.argv.slice(2);
const blocks = new Map();
let cur = null;
for (const line of readFileSync(fixturesPath, "utf8").split("\n")) {
  if (line.startsWith("test ")) {
    cur = { head: line, nodes: [], exp: [] };
    blocks.set(line.split(" ")[1], cur);
  } else if (line.startsWith("n ")) cur.nodes.push(line);
}
const re = filter ? new RegExp(filter) : null;
for (const line of readFileSync(resultsPath, "utf8").split("\n")) {
  if (!line.startsWith("{")) continue;
  const r = JSON.parse(line);
  if (r.pass || (re && !re.test(r.id))) continue;
  const b = blocks.get(r.id);
  console.log(`== ${r.id} diff=${r.diff} calls=${r.calls}`);
  const badSet = new Set(r.bad.map((x) => x[0]));
  b.nodes.forEach((n, i) => {
    const bad = r.bad.find((x) => x[0] === i);
    console.log(`${badSet.has(i) ? "X" : " "} ${i}: ${n.slice(2)}${bad ? `   exp ${bad.slice(1, 5).join(",")} got ${bad.slice(5).join(",")}` : ""}`);
  });
}
