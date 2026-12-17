import { readFileSync } from "node:fs";
import { join } from "node:path";

const [fixturesDir] = process.argv.slice(2);
const tests = readFileSync(join(fixturesDir, "tests.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l));
const bundles = {
  "flex lines": ["flex-wrap-column", "flex-wrap-reverse", "align-content-wrapped", "gap-distinct-axes"],
  "auto margins": ["auto-margin"],
  "content distribution and overflow alignment": ["justify-content-around-evenly", "safe-alignment", "justify-content-left-right"],
  "baseline alignment": ["align-baseline"],
  "reverse directions": ["flex-reverse"],
  "percentages of margins, paddings and gaps": ["percent-margin", "percent-padding", "gap-percent"],
  "positioning": ["relative-offset", "abs-inset-size", "abs-cb-ancestor", "root-inset", "position-other"],
  "sizing keywords": ["size-keyword", "flex-basis-keyword"],
  "scrollbar gutters": ["scrollbar-gutter"],
  "direction per element, writing modes": ["mixed-direction", "writing-mode"],
  "grid placement": ["grid-auto-placement", "grid-span", "grid-line-names", "grid-implicit-tracks", "grid-auto-flow"],
  "grid track sizing": ["grid-row-tracks", "grid-track-auto", "grid-track-min-content", "grid-track-minmax", "grid-track-fit-content", "grid-track-percent", "grid-track-repeat"],
  "grid alignment": ["grid-content-alignment", "grid-justify-self", "grid-abs-area"],
  "flex-wrap: balance": ["flex-wrap-balance"],
  "block layout": ["display-block-container", "float", "display-other"],
  "containment": ["contain"],
};
const owner = {};
for (const [b, tags] of Object.entries(bundles)) for (const t of tags) owner[t] = b;
const unknown = new Set();
for (const t of tests) for (const m of t.missing) if (!owner[m]) unknown.add(m);
if (unknown.size) console.log("unassigned:", [...unknown].join(", "));
const blocked = tests.filter((t) => t.missing.length);
const need = (t) => new Set(t.missing.map((m) => owner[m]));
const fixtureKey = (t) => `${t.group}/${t.fixture}`;
const chosen = new Set();
let open = tests.length - blocked.length;
console.log(`expressible now: ${open} of ${tests.length}`);
for (const b of Object.keys(bundles)) {
  const alone = blocked.filter((t) => { const n = need(t); return n.size === 1 && n.has(b); });
  const any = blocked.filter((t) => need(t).has(b));
  console.log(`alone ${b}: ${alone.length} tests, ${new Set(alone.map(fixtureKey)).size} fixtures; needed by ${any.length} tests, ${new Set(any.map(fixtureKey)).size} fixtures; by group ${JSON.stringify(Object.fromEntries([...new Set(any.map((t) => t.group))].map((g) => [g, any.filter((t) => t.group === g).length])))}`);
}
console.log("greedy:");
for (;;) {
  let best = null, gain = [];
  for (const b of Object.keys(bundles)) {
    if (chosen.has(b)) continue;
    const g = blocked.filter((t) => { const n = need(t); return n.has(b) && [...n].every((x) => x === b || chosen.has(x)); });
    if (g.length > gain.length) { best = b; gain = g; }
  }
  if (!best) break;
  chosen.add(best);
  open += gain.length;
  const groups = Object.fromEntries([...new Set(gain.map((t) => t.group))].map((g) => [g, gain.filter((t) => t.group === g).length]));
  console.log(`${best}: +${gain.length} tests, +${new Set(gain.map(fixtureKey)).size} fixtures ${JSON.stringify(groups)}; expressible ${open}`);
}
const rest = Object.keys(bundles).filter((b) => !chosen.has(b));
console.log(`not reached: ${rest.join(", ")}`);
