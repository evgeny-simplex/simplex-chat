import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";

const [resultsDir] = process.argv.slice(2);
for (const f of readdirSync(resultsDir).sort()) {
  const m = /^results-(.*)\.jsonl$/.exec(f);
  if (!m) continue;
  let calls = 0, n = 0, max = 0;
  for (const line of readFileSync(join(resultsDir, f), "utf8").split("\n")) {
    if (!line.startsWith("{")) continue;
    const r = JSON.parse(line);
    calls += r.calls;
    max = Math.max(max, r.calls);
    n++;
  }
  console.log(`${m[1]}: ${calls} measure calls over ${n} tests, at most ${max} in one`);
}
