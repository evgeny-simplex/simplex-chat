import { readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";

const [root, ...dirs] = process.argv.slice(2);
const features = {
  order: /[;"'\s{]order\s*:/,
  "visibility: collapse": /visibility\s*:\s*collapse/,
  "grid-template-areas": /grid-template-areas|grid-template\s*:[^;"]*"/,
  "placement by area name": /grid-(area|row|column)(-start|-end)?\s*:\s*(?!auto\b|span\b|inherit\b|initial\b|unset\b|revert\b)[a-z][\w-]*\s*[;"'}]/,
  subgrid: /subgrid/,
  "first or last baseline": /(align|justify)-(content|self|items)\s*:\s*(first|last)\s+baseline/,
  "baseline content alignment or justify-self": /(align|justify)-content\s*:\s*(first\s+|last\s+)?baseline|justify-(self|items)\s*:\s*(first\s+|last\s+)?baseline/,
  "left or right": /(justify|align)-(content|self|items)\s*:\s*(safe\s+|unsafe\s+)?(left|right)\b/,
  "replaced element": /<(img|canvas|video|svg|iframe|input)\b/,
};
const skipped = ["support", "resources", "reference", "references", "grid-lanes", "parsing", "animation", "getcomputedstyle", "interactive"];
const kindOf = (path, text) =>
  /-crash\b|\/crashtests\//.test(path)
    ? "crashtest"
    : /check-layout-th\.js|checkLayout\(/.test(text)
      ? "check-layout"
      : /rel=["']?(mis)?match/.test(text)
        ? "reftest"
        : /testharness\.js/.test(text)
          ? "testharness"
          : "other";
const byDir = {}, byFeature = Object.fromEntries(Object.keys(features).map((k) => [k, {}]));
const add = (counts, kind) => (counts[kind] = (counts[kind] ?? 0) + 1);
function walk(dir) {
  for (const name of readdirSync(dir).sort()) {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) {
      if (!skipped.includes(name)) walk(path);
      continue;
    }
    if (!/\.(html|htm|xht|xhtml|svg)$/.test(name) || /-(ref|notref)\.|^ref-|-expected\./.test(name)) continue;
    const text = readFileSync(path, "utf8"), kind = kindOf(path, text);
    const parts = relative(root, path).split("/");
    add((byDir[parts.length > 3 ? parts.slice(0, 3).join("/") : parts.slice(0, 2).join("/")] ??= {}), kind);
    for (const [feature, re] of Object.entries(features)) if (re.test(text)) add(byFeature[feature], kind);
  }
}
for (const d of dirs) walk(join(root, d));
console.log("## tests by directory and kind");
for (const [d, counts] of Object.entries(byDir)) console.log(`${d}\t${JSON.stringify(counts)}`);
console.log("## tests by feature and kind");
for (const [f, counts] of Object.entries(byFeature)) console.log(`${f}\t${JSON.stringify(counts)}`);
