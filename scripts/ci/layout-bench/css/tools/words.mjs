import { readFileSync } from "node:fs";

const [path, ...levels] = process.argv.slice(2);
const html = readFileSync(path, "utf8");
const headings = [...html.matchAll(/<h([2-6])[^>]*data-level="([^"]+)"[^>]*>/g)].map((m) => ({ level: m[2], at: m.index }));
const skipClass = /\b(example|note|issue|figure|advisement|def|propdef|index|railroad)\b/;
const voids = new Set(["br", "img", "hr", "meta", "link", "input", "wbr", "source", "col", "area", "base", "embed", "param", "track"]);
const closesSibling = { li: ["li"], dt: ["dt", "dd"], dd: ["dt", "dd"], td: ["td", "th"], th: ["td", "th"], tr: ["td", "th", "tr"], p: ["p"] };

function normativeWords(fragment) {
  let out = "", skipping = 0;
  const stack = [];
  const pop = () => {
    if (stack.pop().skip) skipping--;
  };
  for (const m of fragment.matchAll(/<(\/?)([a-zA-Z][\w-]*)([^>]*)>|([^<]+)/g)) {
    if (m[4] !== undefined) {
      if (!skipping) out += m[4] + " ";
      continue;
    }
    const [, close, tag, attrs] = m;
    const name = tag.toLowerCase();
    if (voids.has(name) || attrs.trim().endsWith("/")) continue;
    if (close) {
      if (!stack.some((e) => e.name === name)) continue;
      while (stack.length && stack[stack.length - 1].name !== name) pop();
      pop();
      continue;
    }
    while (stack.length && (closesSibling[name] ?? []).includes(stack[stack.length - 1].name)) pop();
    const cls = /class="([^"]*)"/.exec(attrs)?.[1] ?? "";
    const skip = skipping > 0 || ["pre", "figure", "details", "table", "style", "script"].includes(name) || skipClass.test(cls);
    stack.push({ name, skip });
    if (skip) skipping++;
  }
  return out.replace(/&[a-z#0-9]+;/g, " ").split(/\s+/).filter((w) => /[A-Za-z0-9]/.test(w)).length;
}

for (const level of levels) {
  const i = headings.findIndex((h) => h.level === level);
  if (i < 0) {
    console.log(`${level}\tmissing`);
    continue;
  }
  const depth = level.split(".").length;
  let j = i + 1;
  while (j < headings.length && headings[j].level.split(".").length > depth) j++;
  const end = j < headings.length ? headings[j].at : html.indexOf("</main>", headings[i].at);
  console.log(`${normativeWords(html.slice(headings[i].at, end))}\t${level}`);
}
