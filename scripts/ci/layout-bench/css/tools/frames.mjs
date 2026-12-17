import { readFileSync, readdirSync, existsSync } from "node:fs";
import { join } from "node:path";

const [dir, reference] = process.argv.slice(2);
const files = readdirSync(dir).filter((f) => f.endsWith(".frames"));
const engines = [...new Set(files.map((f) => f.split(".")[0]))].sort();
const scenarios = [...new Set(files.map((f) => f.split(".").slice(1, -2).join(".")))].sort();
console.log(`${files.length} files; engines ${engines.join(", ")}`);
for (const s of scenarios) {
  for (const d of ["ltr", "rtl"]) {
    const refPath = join(dir, `${reference}.${s}.${d}.frames`);
    if (!existsSync(refPath)) continue;
    const ref = readFileSync(refPath, "utf8").trim().split("\n");
    const cells = engines.filter((e) => e !== reference).map((e) => {
      const p = join(dir, `${e}.${s}.${d}.frames`);
      if (!existsSync(p)) return `${e} —`;
      const got = readFileSync(p, "utf8").trim().split("\n");
      const diff = ref.filter((line, k) => got[k] !== line).length + Math.abs(ref.length - got.length);
      return `${e} ${diff ? `${diff} of ${ref.length} differ` : "equal"}`;
    });
    console.log(`${s} ${d}: ${cells.join("; ")}`);
  }
}
