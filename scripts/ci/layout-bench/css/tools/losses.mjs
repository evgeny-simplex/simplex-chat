import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";

const [fixturesDir, resultsDir] = process.argv.slice(2);
const tests = readFileSync(join(fixturesDir, "tests.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l));
const runs = {};
for (const f of readdirSync(resultsDir)) {
  const m = /^results-f1-css-?(.*)\.jsonl$/.exec(f);
  if (!m) continue;
  const map = new Map();
  for (const line of readFileSync(join(resultsDir, f), "utf8").split("\n")) {
    if (line.startsWith("{")) {
      const r = JSON.parse(line);
      map.set(r.id, r.pass);
    }
  }
  runs[m[1] || "f1-css"] = map;
}
const singles = ["flexed", "all", "static", "automin", "definite", "intrinsic", "base", "pad", "factor", "cache"];
const expressible = tests.filter((t) => !t.missing.length);
const base = runs["f1-css"];
const byFixture = (ts) => {
  const counts = new Map();
  for (const t of ts) counts.set(t.fixture, (counts.get(t.fixture) ?? 0) + 1);
  return [...counts].map(([f, n]) => `${f} (${n})`).join(", ");
};
console.log("## tests f1-css passes and a build fails");
for (const build of Object.keys(runs).sort()) {
  const lost = expressible.filter((t) => base.get(t.id) && !runs[build].get(t.id));
  if (lost.length) console.log(`${build}: ${lost.length}: ${byFixture(lost)}`);
}
console.log("## builds failing each test that all ten corrections lose");
for (const t of expressible.filter((t) => base.get(t.id) && !runs.fixes.get(t.id))) {
  console.log(`${t.id}: ${Object.keys(runs).filter((b) => !runs[b].get(t.id)).sort().join(", ")}`);
}
console.log("## leave-one-out builds failing each test that passes only with the corrections together");
for (const t of expressible.filter((t) => !base.get(t.id) && runs.fixes.get(t.id) && !singles.some((s) => runs[s].get(t.id)))) {
  console.log(`${t.id}: ${singles.filter((s) => !runs[`fixes-no-${s}`].get(t.id)).map((s) => `fixes-no-${s}`).join(", ")}`);
}
