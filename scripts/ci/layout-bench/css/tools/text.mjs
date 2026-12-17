import { readFileSync } from "node:fs";
import { join } from "node:path";

const [fixturesDir, resultsDir] = process.argv.slice(2);
const tests = readFileSync(join(fixturesDir, "tests.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l));
const load = (e) => {
  const m = new Map();
  for (const line of readFileSync(join(resultsDir, `results-${e}.jsonl`), "utf8").split("\n")) {
    if (line.startsWith("{")) {
      const r = JSON.parse(line);
      m.set(r.id, r);
    }
  }
  return m;
};
const base = load("f1-css"), fixes = load("f1-css-fixes");
const text = tests.filter((t) => t.uses.includes("text"));
const fx = (ts) => new Set(ts.map((t) => `${t.group}/${t.fixture}`)).size;
const expressible = text.filter((t) => !t.missing.length);
console.log(`text tests ${text.length} (${fx(text)} fixtures), expressible ${expressible.length} (${fx(expressible)})`);
console.log(`pass f1-css ${expressible.filter((t) => base.get(t.id)?.pass).length}, fixes ${expressible.filter((t) => fixes.get(t.id)?.pass).length}`);
const byGroup = {};
for (const t of text) byGroup[t.group] = (byGroup[t.group] || 0) + 1;
console.log(JSON.stringify(byGroup));
const missing = {};
for (const t of text) for (const m of t.missing) missing[m] = (missing[m] || 0) + 1;
console.log(Object.entries(missing).sort((a, b) => b[1] - a[1]).map(([k, v]) => `${k} ${v}`).join(", "));
const calls = [...expressible].map((t) => [t.id, base.get(t.id)?.calls, fixes.get(t.id)?.calls]);
const sum = (i) => calls.reduce((s, c) => s + (c[i] || 0), 0);
console.log(`measure calls over expressible text tests: f1-css ${sum(1)}, fixes ${sum(2)}`);
const fails = expressible.filter((t) => !fixes.get(t.id)?.pass);
console.log(`failing in fixes: ${[...new Set(fails.map((t) => t.fixture))].join(", ")}`);
const baseFail = expressible.filter((t) => !base.get(t.id)?.pass);
console.log(`failing in f1-css: ${[...new Set(baseFail.map((t) => t.fixture))].join(", ")}`);
