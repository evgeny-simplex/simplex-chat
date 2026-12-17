import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";

const [root, ...groups] = process.argv.slice(2);
const auto = (v) => v === undefined || v === "auto";
const plain = (v) => auto(v) || v === "normal" || v === "stretch";
const axes = [
  { name: "x", start: "left", end: "right", self: "justify-self", items: "justify-items", margins: ["margin-left", "margin-right"] },
  { name: "y", start: "top", end: "bottom", self: "align-self", items: "align-items", margins: ["margin-top", "margin-bottom"] },
];
const counts = {};
const add = (key, group, fixture) => ((counts[key] ??= {})[group] ??= new Set()).add(fixture);

for (const group of groups) {
  for (const file of readdirSync(join(root, group)).sort()) {
    if (!file.endsWith("__border_box_ltr.xml")) continue;
    const fixture = file.replace("__border_box_ltr.xml", "");
    const xml = readFileSync(join(root, group, file), "utf8");
    const stack = [];
    for (const m of xml.slice(xml.indexOf("<input>"), xml.indexOf("</input>")).matchAll(/<(\/?)(div|text)\b([^>]*?)(\/?)>/g)) {
      if (m[1]) {
        stack.pop();
        continue;
      }
      const a = Object.fromEntries([...m[3].matchAll(/([\w-]+)="([^"]*)"/g)].map((p) => [p[1], p[2]]));
      const parent = stack[stack.length - 1];
      if (!m[4]) stack.push(a);
      if (parent === undefined || a.position !== "absolute") continue;
      add("absolutely positioned children", group, fixture);
      for (const x of axes) {
        if (auto(a[x.start]) || auto(a[x.end])) continue;
        add(`both insets in ${x.name}`, group, fixture);
        if (!plain(a[x.self])) add(`both insets in ${x.name}, ${x.self}: ${a[x.self]}`, group, fixture);
        else if (!plain(parent[x.items])) add(`both insets in ${x.name}, ${x.self} auto, parent's ${x.items}: ${parent[x.items]}`, group, fixture);
        if (x.margins.some((k) => a[k] === "auto")) add(`both insets in ${x.name}, an auto margin`, group, fixture);
      }
    }
  }
}
for (const [key, byGroup] of Object.entries(counts).sort()) {
  console.log(`${key}\t${Object.entries(byGroup).map(([g, s]) => `${g} ${s.size}`).join(", ")}`);
  if (process.env.LIST) for (const [g, s] of Object.entries(byGroup)) console.log(`  ${g}: ${[...s].join(" ")}`);
}
