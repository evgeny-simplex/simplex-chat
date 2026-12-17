import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";

const [fixturesDir, resultsDir, best, listMode] = process.argv.slice(2);
const tests = readFileSync(join(fixturesDir, "tests.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l));
const runs = {};
for (const f of readdirSync(resultsDir)) {
  const m = /^results-(.*)\.jsonl$/.exec(f);
  if (!m) continue;
  const map = new Map();
  for (const line of readFileSync(join(resultsDir, f), "utf8").split("\n")) {
    if (line.startsWith("{")) {
      const r = JSON.parse(line);
      map.set(r.id, r.pass);
    }
  }
  runs[m[1]] = map;
}
const singles = ["flexed", "all", "static", "automin", "definite", "intrinsic", "base", "pad", "factor", "cache"];
const base = runs["f1-css"];
const failing = tests.filter((t) => !t.missing.length && !base.get(t.id));
const fixture = (t) => `${t.group}/${t.fixture}`;
const byFix = Object.fromEntries(singles.map((s) => [s, { tests: 0, fixtures: new Set(), only: 0 }]));
let combo = 0, comboFixtures = new Set(), still = [];
for (const t of failing) {
  const passing = singles.filter((s) => runs[`f1-css-${s}`]?.get(t.id));
  for (const s of passing) {
    byFix[s].tests++;
    byFix[s].fixtures.add(fixture(t));
    if (passing.length === 1) byFix[s].only++;
  }
  if (!passing.length) {
    if (runs[`f1-css-${best}`]?.get(t.id)) {
      combo++;
      comboFixtures.add(fixture(t));
    } else {
      still.push(t);
    }
  }
}
console.log(`failing expressible in f1-css: ${failing.length} tests, ${new Set(failing.map(fixture)).size} fixtures`);
for (const s of singles) console.log(`${s}: ${byFix[s].tests} tests (${byFix[s].only} by it alone), ${byFix[s].fixtures.size} fixtures`);
console.log(`only by the combination ${best}: ${combo} tests, ${comboFixtures.size} fixtures`);
console.log(`failing in ${best} and every single fix: ${still.length} tests, ${new Set(still.map(fixture)).size} fixtures`);
const lost = tests.filter((t) => !t.missing.length && base.get(t.id) && !runs[`f1-css-${best}`]?.get(t.id));
console.log(`passing in f1-css, failing in ${best}: ${lost.length} tests, ${new Set(lost.map(fixture)).size} fixtures`);
if (listMode === "still") console.log([...new Set(still.map(fixture))].join("\n"));
if (listMode === "combo") console.log([...comboFixtures].join("\n"));
if (listMode === "lost") console.log([...new Set(lost.map(fixture))].join("\n"));
if (listMode && singles.includes(listMode)) console.log([...byFix[listMode].fixtures].join("\n"));
if (listMode === "lists") for (const s of singles) console.log(`## ${s}: ${[...byFix[s].fixtures].map((f) => f.replace(/^[a-z]+\//, "")).join(", ")}`);
