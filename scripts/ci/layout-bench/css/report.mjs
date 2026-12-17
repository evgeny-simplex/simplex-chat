import { readFileSync } from "node:fs";

const args = process.argv.slice(2);
const option = (name) => args.filter((_, k) => args[k - 1] === name);
const tests = readFileSync(option("--tests")[0], "utf8").trim().split("\n").map((l) => JSON.parse(l));
const features = JSON.parse(readFileSync(option("--features")[0], "utf8"));
const allRuns = option("--results").map((spec) => {
  const [target, engine, path] = spec.split(":");
  const results = new Map();
  for (const line of readFileSync(path, "utf8").split("\n")) {
    if (!line.startsWith("{")) continue;
    const r = JSON.parse(line);
    results.set(r.id, r);
  }
  return { target, engine, results };
});
const mainEngines = (option("--main")[0] || "").split(",").filter(Boolean);
const baseEngine = option("--base")[0];
const runs = mainEngines.length ? allRuns.filter((r) => mainEngines.includes(r.engine)) : allRuns;
const outside = new Set(["display-block-container", "float"]);
const groups = [...new Set(tests.map((t) => t.group))];
const pct = (n, d) => (d ? `${((100 * n) / d).toFixed(1)}%` : "—");

function classify(t, run) {
  if (t.missing.some((f) => outside.has(f))) return "outside";
  if (t.missing.length) return "missing";
  const r = run.results.get(t.id);
  if (!r) return "crashed";
  if (r.pass) return "pass";
  return r.diff <= 1 ? "rounding" : "layout";
}

const out = [];
const print = (s = "") => out.push(s);

print("### Pass rate by fixture group");
print();
print(`| Group | Fixtures | Tests | Expressible | ${runs.map((r) => `Passed, ${r.engine} on ${r.target}`).join(" | ")} | ${runs.map((r) => `Fixtures with 4 of 4, ${r.engine} on ${r.target}`).join(" | ")} |`);
print(`|---|---|---|---|${runs.map(() => "---").join("|")}|${runs.map(() => "---").join("|")}|`);
for (const g of [...groups, "all"]) {
  const ts = tests.filter((t) => g === "all" || t.group === g);
  const fixtures = new Set(ts.map((t) => `${t.group}/${t.fixture}`));
  const expressible = ts.filter((t) => !t.missing.length).length;
  const passed = runs.map((run) => ts.filter((t) => classify(t, run) === "pass").length);
  const whole = runs.map((run) => {
    let n = 0;
    for (const f of fixtures) if (ts.filter((t) => `${t.group}/${t.fixture}` === f).every((t) => classify(t, run) === "pass")) n++;
    return n;
  });
  print(`| ${g} | ${fixtures.size} | ${ts.length} | ${expressible} (${pct(expressible, ts.length)}) | ${passed.map((p) => `${p} (${pct(p, ts.length)}; ${pct(p, expressible)} of expressible)`).join(" | ")} | ${whole.map((w) => `${w} (${pct(w, fixtures.size)})`).join(" | ")} |`);
}

print();
print("### Failure classes");
print();
const classes = ["pass", "rounding", "layout", "missing", "outside", "crashed"];
print(`| Engine, target | Group | ${classes.join(" | ")} |`);
print(`|---|---|${classes.map(() => "---").join("|")}|`);
for (const run of runs) {
  for (const g of [...groups, "all"]) {
    const ts = tests.filter((t) => g === "all" || t.group === g);
    const counts = classes.map((c) => ts.filter((t) => classify(t, run) === c).length);
    print(`| ${run.engine}, ${run.target} | ${g} | ${counts.join(" | ")} |`);
  }
}

print();
print("### Pass rate by CSS feature");
print();
print("Tests that use the feature; for a feature F1 lacks, the tests it alone keeps out of the harness.");
print();
print(`| Feature | Spec | In F1 | Tests | Blocked by it alone | ${runs.map((r) => `Passed, ${r.engine} on ${r.target}`).join(" | ")} |`);
print(`|---|---|---|---|---|${runs.map(() => "---").join("|")}|`);
const rows = Object.entries(features).map(([f, [spec, supported]]) => {
  const ts = tests.filter((t) => t.uses.includes(f));
  const alone = tests.filter((t) => t.missing.length === 1 && t.missing[0] === f).length;
  return { f, spec, supported, ts, alone };
});
rows.sort((a, b) => b.ts.length - a.ts.length);
for (const { f, spec, supported, ts, alone } of rows) {
  if (!ts.length) continue;
  const passed = runs.map((run) => ts.filter((t) => classify(t, run) === "pass").length);
  print(`| ${f} | ${spec} | ${supported ? "yes" : "no"} | ${ts.length} | ${supported ? "—" : alone} | ${passed.map((p) => `${p} (${pct(p, ts.length)})`).join(" | ")} |`);
}

print();
print("### Missing features in the order that unblocks the most tests");
print();
print("Each step adds the feature that makes the most further tests expressible, given the features above it.");
print();
print("| Step | Feature | Spec | Tests made expressible | Cumulative expressible |");
print("|---|---|---|---|---|");
const chosen = new Set();
let expressible = tests.filter((t) => !t.missing.length).length;
const candidates = Object.keys(features).filter((f) => !features[f][1] && !outside.has(f));
for (let step = 1; step <= candidates.length; step++) {
  let best = null, gain = 0;
  for (const f of candidates) {
    if (chosen.has(f)) continue;
    const n = tests.filter((t) => t.missing.length && t.missing.includes(f) && t.missing.every((m) => m === f || chosen.has(m))).length;
    if (n > gain) {
      best = f;
      gain = n;
    }
  }
  if (!best) break;
  chosen.add(best);
  expressible += gain;
  print(`| ${step} | ${best} | ${features[best][0]} | ${gain} | ${expressible} (${pct(expressible, tests.length)}) |`);
}

const base = allRuns.find((r) => r.engine === baseEngine);
const variants = base ? allRuns.filter((r) => r.target === base.target && r !== base && !mainEngines.includes(r.engine)) : [];
if (variants.length) {
  print();
  print(`### Experimental fixes against ${base.engine} on ${base.target}`);
  print();
  print(`| Engine | Passed | Gained | Lost | ${groups.map((g) => `Passed, ${g}`).join(" | ")} |`);
  print(`|---|---|---|---|${groups.map(() => "---").join("|")}|`);
  for (const run of variants) {
    const passed = tests.filter((t) => classify(t, run) === "pass");
    const gained = passed.filter((t) => classify(t, base) !== "pass").length;
    const lost = tests.filter((t) => classify(t, base) === "pass" && classify(t, run) !== "pass").length;
    const byGroup = groups.map((g) => passed.filter((t) => t.group === g).length);
    print(`| ${run.engine} | ${passed.length} | ${gained} | ${lost} | ${byGroup.join(" | ")} |`);
  }
}

const engines = [...new Set(allRuns.map((r) => r.engine))];
const targets = [...new Set(allRuns.map((r) => r.target))];
if (targets.length > 1) {
  print();
  print(`### Targets compared with ${targets[0]}`);
  print();
  print(`| Engine | ${targets.slice(1).map((t) => `Tests with other frames on ${t}`).join(" | ")} |`);
  print(`|---|${targets.slice(1).map(() => "---").join("|")}|`);
  for (const e of engines) {
    const ref = allRuns.find((r) => r.engine === e && r.target === targets[0]);
    const cells = targets.slice(1).map((target) => {
      const other = allRuns.find((r) => r.engine === e && r.target === target);
      if (!ref || !other) return "—";
      let n = 0;
      for (const [id, r] of ref.results) {
        const s = other.results.get(id);
        if (!s || JSON.stringify(s.bad) !== JSON.stringify(r.bad)) n++;
      }
      return `${n} of ${ref.results.size}`;
    });
    print(`| ${e} | ${cells.join(" | ")} |`);
  }
}
console.log(out.join("\n"));
