import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const FEATURES = {
  "flex-row-column": ["css-flexbox-1 5.1", true],
  "flex-reverse": ["css-flexbox-1 5.1", false],
  "flex-wrap-row": ["css-flexbox-1 5.2", true],
  "flex-wrap-column": ["css-flexbox-1 5.2", false],
  "flex-wrap-reverse": ["css-flexbox-1 5.2", false],
  "flex-wrap-balance": ["Chrome flex-wrap: balance, flex-line-count (no CSS spec)", false],
  "flex-grow-shrink": ["css-flexbox-1 7.2.1, 7.2.2, 9.7", true],
  "flex-basis-length": ["css-flexbox-1 7.2.3", true],
  "flex-basis-keyword": ["css-flexbox-1 7.2.3; css-sizing-3 3.2", false],
  "justify-content-basic": ["css-flexbox-1 8.2", true],
  "justify-content-around-evenly": ["css-flexbox-1 8.2; css-align-3 3.1", false],
  "justify-content-left-right": ["css-align-3 5.1", false],
  "align-self-basic": ["css-flexbox-1 8.3", true],
  "align-baseline": ["css-flexbox-1 8.3, 9.4 step 8; css-align-3 9", false],
  "align-content-wrapped": ["css-flexbox-1 8.4", false],
  "align-content-single-line": ["css-flexbox-1 8.4; css-align-3 5.1", true],
  "wrap-line-stretch": ["css-flexbox-1 8.4 (normal behaves as stretch), 9.4 step 15", true],
  "safe-alignment": ["css-align-3 4.4", false],
  "auto-margin": ["css-flexbox-1 8.1; css-grid-1 11.2", false],
  "percent-margin": ["css-box-3 3.1 (percentages of the containing block's inline size)", false],
  "percent-padding": ["css-box-3 4.1", false],
  "padding-border": ["css-box-3 4, 5", true],
  "content-box": ["css-sizing-3 4 (box-sizing)", true],
  "size-length": ["css-sizing-3 3.1", true],
  "size-percent": ["css-sizing-3 3.1, 5.2", true],
  "size-keyword": ["css-sizing-3 3.2; css-sizing-4 6 (stretch)", false],
  "min-max-size": ["css-sizing-3 3.1", true],
  "aspect-ratio": ["css-sizing-4 5", true],
  "gap-length": ["css-align-3 8.1", true],
  "gap-percent": ["css-align-3 8.1", false],
  "gap-distinct-axes": ["css-align-3 8.1 (row-gap and column-gap apart)", false],
  "abs-inset": ["css-position-3 3, 4", true],
  "abs-static-position": ["css-position-3 4.1 (static position); css-flexbox-1 4.1", true],
  "abs-inset-size": ["css-position-3 5.1 (size from opposite insets)", false],
  "abs-cb-ancestor": ["css-position-3 2.1 (containing block above the parent)", false],
  "relative-offset": ["css-position-3 3.4", false],
  "position-other": ["css-position-3 2 (fixed, sticky)", false],
  "root-inset": ["css-position-3 3 (insets of the absolutely positioned test root)", false],
  "overflow-hidden": ["css-overflow-3 3; css-flexbox-1 4.5 (scroll containers)", true],
  "scrollbar-gutter": ["css-overflow-3 3 (scrollbars take up space); css-overflow-4 scrollbar-gutter", false],
  "display-none": ["css-display-3 2.5", true],
  "display-block-container": ["CSS 2 9.4.1 block formatting context", false],
  "display-other": ["css-display-3 2", false],
  "float": ["CSS 2 9.5 floats", false],
  "contain": ["css-contain-2", false],
  "writing-mode": ["css-writing-modes-4 3", false],
  "mixed-direction": ["css-writing-modes-4 2.1 (direction per element)", false],
  "text": ["css-sizing-3 5 (intrinsic sizes of text); Ahem metrics", true],
  "grid-track-length-fr-max": ["css-grid-1 7.2", true],
  "grid-track-auto": ["css-grid-1 7.2.3, 11.5", false],
  "grid-track-min-content": ["css-grid-1 7.2.3", false],
  "grid-track-minmax": ["css-grid-1 7.2.3", false],
  "grid-track-fit-content": ["css-grid-1 7.2.3", false],
  "grid-track-percent": ["css-grid-1 7.2.3", false],
  "grid-track-repeat": ["css-grid-1 7.2.3 (repeat())", false],
  "grid-line-names": ["css-grid-1 7.2.2, 8.3", false],
  "grid-row-tracks": ["css-grid-1 7.2 (grid-template-rows)", false],
  "grid-implicit-tracks": ["css-grid-1 7.5, 7.6", false],
  "grid-auto-flow": ["css-grid-1 7.7", false],
  "grid-auto-placement": ["css-grid-1 8.5", false],
  "grid-span": ["css-grid-1 8.3, 11.5.3", false],
  "grid-explicit-placement": ["css-grid-1 8.3", true],
  "grid-content-alignment": ["css-grid-1 10.5; css-align-3 5.1", false],
  "grid-justify-self": ["css-grid-1 10.3; css-align-3 6.1", false],
  "grid-abs-area": ["css-grid-1 9.1", false],
};

const [xmlRoot, outDir, ...groups] = process.argv.slice(2);

function unescape(s) {
  return s
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n)))
    .replace(/&amp;/g, "&");
}

function parseXml(text) {
  const top = { name: "#document", attrs: {}, children: [], text: "" };
  const stack = [top];
  const re = /<(\/?)([A-Za-z][\w-]*)((?:\s+[\w-]+="[^"]*")*)\s*(\/?)>|([^<]+)/g;
  for (const m of text.matchAll(re)) {
    const parent = stack[stack.length - 1];
    if (m[5] !== undefined) {
      parent.text += unescape(m[5]);
      continue;
    }
    if (m[1]) {
      stack.pop();
      continue;
    }
    const attrs = {};
    for (const a of m[3].matchAll(/([\w-]+)="([^"]*)"/g)) attrs[a[1]] = unescape(a[2]);
    const el = { name: m[2], attrs, children: [], text: "" };
    parent.children.push(el);
    if (!m[4]) stack.push(el);
  }
  return top.children[0];
}

function child(el, name) {
  return el.children.find((c) => c.name === name);
}

function px(v) {
  const m = /^(-?[0-9.eE+-]+)px$/.exec(v);
  return m ? Number(m[1]) : null;
}

function pct(v) {
  const m = /^(-?[0-9.eE+-]+)%$/.exec(v);
  return m ? Number(m[1]) : null;
}

function splitTop(v) {
  const out = [];
  let depth = 0, cur = "";
  for (const c of v.trim()) {
    if (c === "(" || c === "[") depth++;
    if (c === ")" || c === "]") depth--;
    if (c === " " && depth === 0) {
      if (cur) out.push(cur);
      cur = "";
    } else {
      cur += c;
    }
  }
  if (cur) out.push(cur);
  return out;
}

function translateTest(group, fileName, xml) {
  const test = parseXml(xml);
  const name = test.attrs.name;
  const sep = name.lastIndexOf("__");
  const fixture = name.slice(0, sep), variant = name.slice(sep + 2);
  const rtl = variant.endsWith("_rtl");
  const rounding = test.attrs["use-rounding"] !== "false";
  const viewport = child(test, "viewport").attrs;
  const input = child(test, "input").children[0];
  const expected = child(test, "expectations").children[0];
  const uses = new Set(), missing = new Set();
  const lines = [], expects = [];

  const use = (f) => {
    if (!(f in FEATURES)) throw new Error(`unknown feature ${f}`);
    uses.add(f);
    if (!FEATURES[f][1]) missing.add(f);
  };

  function edge(a, side) {
    const pad = a[`padding-${side}`], border = a[`border-${side}`];
    let total = 0;
    for (const v of [pad, border]) {
      if (v === undefined) continue;
      const n = px(v);
      if (n === null) use("percent-padding");
      else total += n;
    }
    if ((pad !== undefined && px(pad) !== 0) || (border !== undefined && px(border) !== 0)) use("padding-border");
    return total;
  }

  function sizeOf(v, extra) {
    if (v === undefined || v === "auto") return "auto";
    const n = px(v);
    if (n !== null) return String(n + extra);
    const p = pct(v);
    if (p !== null) {
      use("size-percent");
      return extra ? `${p}%+${extra}` : `${p}%`;
    }
    use("size-keyword");
    return "auto";
  }

  function alignOf(v, grid) {
    if (v === undefined || v === "auto" || v === "normal" || v === "stretch") return "stretch";
    if (/^safe\b/.test(v)) {
      use("safe-alignment");
      return "start";
    }
    const w = v.replace(/^unsafe\s+/, "");
    if (/baseline/.test(w)) {
      use("align-baseline");
      return "start";
    }
    if (["flex-start", "start", "self-start"].includes(w)) return "start";
    if (["flex-end", "end", "self-end"].includes(w)) return "end";
    if (w === "center") return "center";
    use(grid ? "grid-justify-self" : "align-self-basic");
    return "start";
  }

  function hiddenSubtree(el, parent, exp) {
    const index = lines.length;
    lines.push(`n ${parent}`);
    expects.push(exp);
    el.children.forEach((c, k) => hiddenSubtree(c, index, exp.children[k]));
  }

  function walk(el, parentIndex, parent, exp) {
    const a = el.attrs;
    const index = lines.length;
    const display = a.display || "flex";
    const out = [];
    const isRoot = parent === null;
    if (display === "none") {
      use("display-none");
      lines.push(`n ${parentIndex} hide`);
      expects.push(exp);
      el.children.forEach((c, k) => hiddenSubtree(c, index, exp.children[k]));
      return;
    }
    const elements = el.children;
    if (display === "block") {
      if (elements.length > 0) use("display-block-container");
    } else if (display !== "flex" && display !== "grid") {
      use("display-other");
    }
    if (a["writing-mode"] !== undefined && !/horizontal/.test(a["writing-mode"])) use("writing-mode");
    if ((a.direction === "rtl") !== rtl) use("mixed-direction");
    if (a.float !== undefined || a.clear !== undefined) use("float");
    if (a.contain !== undefined) use("contain");
    const position = a.position || "static";
    const parentPositioned = parent !== null && (parent.attrs.position || "static") !== "static";
    const absolute = !isRoot && position === "absolute";
    if (position === "fixed" || position === "sticky") use("position-other");
    const insets = ["left", "top", "right", "bottom"].map((s) => a[s]);
    const hasInset = insets.some((v) => v !== undefined && v !== "auto");
    if (isRoot && hasInset) use("root-inset");
    if (!isRoot && position === "relative" && hasInset) use("relative-offset");
    if (absolute && !parentPositioned) use("abs-cb-ancestor");

    const pad = { left: edge(a, "left"), right: edge(a, "right"), top: edge(a, "top"), bottom: edge(a, "bottom") };
    const contentBox = a["box-sizing"] === "content-box";
    const extraW = contentBox ? pad.left + pad.right : 0;
    const extraH = contentBox ? pad.top + pad.bottom : 0;
    if (contentBox && (extraW || extraH)) use("content-box");

    if (elements.length === 0 && el.name === "text") {
      use("text");
      const segments = el.text.trim().split("​").map((s) => [...s].length);
      out.push(`text=${segments.join(".")}`);
    }

    if (display === "grid") {
      const tracks = [];
      const cols = a["grid-template-columns"];
      if (cols === undefined || cols === "none") {
        use("grid-implicit-tracks");
      } else {
        use("grid-track-length-fr-max");
        for (const t of splitTop(cols)) {
          if (t.startsWith("[")) use("grid-line-names");
          else if (t.startsWith("repeat(")) use("grid-track-repeat");
          else if (t.startsWith("minmax(")) use("grid-track-minmax");
          else if (t.startsWith("fit-content")) use("grid-track-fit-content");
          else if (t === "auto") use("grid-track-auto");
          else if (t === "min-content") use("grid-track-min-content");
          else if (t === "max-content") tracks.push("m");
          else if (/fr$/.test(t)) tracks.push(`f${parseFloat(t)}`);
          else if (px(t) !== null) tracks.push(`p${px(t)}`);
          else if (pct(t) !== null) use("grid-track-percent");
          else throw new Error(`track ${t} in ${name}`);
        }
      }
      if (a["grid-template-rows"] !== undefined && a["grid-template-rows"] !== "none") use("grid-row-tracks");
      if (a["grid-auto-rows"] !== undefined || a["grid-auto-columns"] !== undefined) use("grid-implicit-tracks");
      if (a["grid-auto-flow"] !== undefined) use("grid-auto-flow");
      for (const k of ["justify-content", "align-content"]) {
        const v = a[k];
        if (v !== undefined && !["normal", "start", "flex-start"].includes(v)) use("grid-content-alignment");
      }
      if (a["justify-items"] !== undefined && !["normal", "stretch"].includes(a["justify-items"])) use("grid-justify-self");
      out.push(`grid=${tracks.length ? tracks.join(",") : "p0"}`);
      el.ntracks = tracks.length;
    } else if (elements.length > 0 || display === "flex") {
      const fd = a["flex-direction"] || "row";
      if (fd.endsWith("reverse")) use("flex-reverse");
      else use("flex-row-column");
      const row = !fd.startsWith("column");
      out.push(`dir=${row ? "row" : "col"}`);
      const wrap = a["flex-wrap"] || "nowrap";
      const wrapped = wrap !== "nowrap";
      if (/balance/.test(wrap)) use("flex-wrap-balance");
      if (/wrap-reverse/.test(wrap)) use("flex-wrap-reverse");
      else if (wrapped) {
        if (row) use("flex-wrap-row");
        else use("flex-wrap-column");
        out.push("wrap");
      }
      const jc = a["justify-content"];
      let pack = "start";
      if (jc === undefined || ["normal", "flex-start", "start", "stretch"].includes(jc)) pack = "start";
      else if (/^safe\b/.test(jc)) use("safe-alignment");
      else {
        const w = jc.replace(/^unsafe\s+/, "");
        if (w === "center") pack = "center";
        else if (w === "flex-end" || w === "end") pack = "end";
        else if (w === "space-between") pack = "between";
        else if (w === "space-around" || w === "space-evenly") use("justify-content-around-evenly");
        else if (w === "left" || w === "right") use("justify-content-left-right");
        else throw new Error(`justify-content ${jc} in ${name}`);
      }
      if (jc !== undefined && !["normal", "flex-start", "start", "stretch"].includes(jc)) use("justify-content-basic");
      out.push(`jc=${pack}`);
      const ac = a["align-content"];
      if (wrapped) {
        if (ac === undefined || ac === "normal" || ac === "stretch") {
          if (elements.length > 0) use("wrap-line-stretch");
        } else if (!["flex-start", "start"].includes(ac)) use("align-content-wrapped");
      } else if (ac !== undefined) {
        use("align-content-single-line");
      }
      const cg = a["column-gap"], rg = a["row-gap"];
      const gaps = [cg, rg].map((v) => {
        if (v === undefined) return 0;
        const n = px(v);
        if (n === null) {
          use("gap-percent");
          return 0;
        }
        return n;
      });
      if (cg !== undefined || rg !== undefined) use("gap-length");
      const main = row ? gaps[0] : gaps[1];
      if (wrapped && gaps[0] !== gaps[1]) use("gap-distinct-axes");
      if (main) out.push(`gap=${main}`);
    }
    if (display === "grid") {
      const cg = a["column-gap"], rg = a["row-gap"];
      const gaps = [cg, rg].map((v) => {
        if (v === undefined) return 0;
        const n = px(v);
        if (n === null) {
          use("gap-percent");
          return 0;
        }
        return n;
      });
      if (cg !== undefined || rg !== undefined) use("gap-length");
      if (gaps[0] !== gaps[1]) use("gap-distinct-axes");
      if (gaps[0]) out.push(`gap=${gaps[0]}`);
    }

    const parentDisplay = parent ? parent.attrs.display || "flex" : null;
    const flexItem = !isRoot && !absolute && parentDisplay !== "grid";
    const gridItem = !isRoot && !absolute && parentDisplay === "grid";
    if (flexItem) {
      const grow = a["flex-grow"] !== undefined ? Number(a["flex-grow"]) : 0;
      const shrink = a["flex-shrink"] !== undefined ? Number(a["flex-shrink"]) : 1;
      if (a["flex-grow"] !== undefined || a["flex-shrink"] !== undefined) use("flex-grow-shrink");
      out.push(`grow=${grow}`, `shrink=${shrink}`);
      const basis = a["flex-basis"];
      if (basis !== undefined && basis !== "auto") {
        const n = px(basis), p = pct(basis);
        const extra = (parent.attrs["flex-direction"] || "row").startsWith("column") ? extraH : extraW;
        if (n !== null) {
          use("flex-basis-length");
          out.push(`basis=${n + extra}`);
        } else if (p !== null) {
          use("flex-basis-length");
          out.push(`basis=${extra ? `${p}%+${extra}` : `${p}%`}`);
        } else {
          use("flex-basis-keyword");
        }
      }
      const self = a["align-self"];
      out.push(`al=${alignOf(self !== undefined && self !== "auto" ? self : parent.attrs["align-items"], false)}`);
      if (self !== undefined && self !== "auto") use("align-self-basic");
      else if (parent.attrs["align-items"] !== undefined) use("align-self-basic");
    } else {
      out.push("grow=0", "shrink=0");
    }
    if (gridItem) {
      const rs = a["grid-row-start"], re = a["grid-row-end"], cs = a["grid-column-start"], ce = a["grid-column-end"];
      const line = (start, end) => {
        if (start === undefined) {
          if (end !== undefined && /^-?\d+$/.test(end) && Number(end) > 1) return Number(end) - 2;
          use("grid-auto-placement");
          return 0;
        }
        if (!/^\d+$/.test(start) || Number(start) < 1) {
          use("grid-line-names");
          return 0;
        }
        const s = Number(start);
        if (end !== undefined && end !== "span 1" && !(/^\d+$/.test(end) && Number(end) === s + 1)) {
          if (/^span \d+$/.test(end) || /^\d+$/.test(end)) use("grid-span");
          else use("grid-line-names");
        }
        return s - 1;
      };
      const r = line(rs, re), c = line(cs, ce);
      if (c >= (parent.ntracks || 0)) use("grid-implicit-tracks");
      if (rs !== undefined && cs !== undefined) use("grid-explicit-placement");
      out.push(`cell=${r}.${c}`);
      const js = a["justify-self"];
      const ji = parent.attrs["justify-items"];
      const justify = js !== undefined && js !== "auto" ? js : ji;
      if (justify !== undefined && !["normal", "stretch"].includes(justify)) use("grid-justify-self");
      const self = a["align-self"];
      out.push(`al=${alignOf(self !== undefined && self !== "auto" ? self : parent.attrs["align-items"], false)}`);
      if (self !== undefined && self !== "auto") use("align-self-basic");
    }
    if (absolute) {
      const self = a["align-self"];
      out.push("abs", `al=${alignOf(self !== undefined && self !== "auto" ? self : parent.attrs["align-items"], false)}`);
      if (parentDisplay === "grid" && ["grid-row-start", "grid-row-end", "grid-column-start", "grid-column-end"].some((k) => a[k] !== undefined)) {
        use("grid-abs-area");
      }
      const [l, t, r, b] = insets.map((v) => (v === undefined || v === "auto" ? null : v));
      const resolveInset = (v) => {
        if (v === null) return "auto";
        const n = px(v);
        if (n !== null) return String(n);
        const p = pct(v);
        if (p !== null) return `${p}%`;
        throw new Error(`inset ${v} in ${name}`);
      };
      if (l !== null || r !== null || t !== null || b !== null) use("abs-inset");
      if ((l === null && r === null) || (t === null && b === null)) use("abs-static-position");
      if (l !== null && r !== null && (a.width === undefined || a.width === "auto")) use("abs-inset-size");
      if (t !== null && b !== null && (a.height === undefined || a.height === "auto")) use("abs-inset-size");
      const start = rtl ? r : l, end = rtl ? l : r;
      out.push(`ins=${[start, t, end, b].map(resolveInset).join(",")}`);
    }
    if (isRoot) out.push("al=start");

    const w = sizeOf(a.width, extraW), h = sizeOf(a.height, extraH);
    if (a.width !== undefined || a.height !== undefined) use("size-length");
    if (w !== "auto") out.push(`w=${w}`);
    if (h !== "auto") out.push(`h=${h}`);
    const scroll = ["overflow-x", "overflow-y"].some((k) => a[k] !== undefined && !["visible", "clip"].includes(a[k]));
    for (const [k, key, extra] of [["min-width", "minw", extraW], ["max-width", "maxw", extraW], ["min-height", "minh", extraH], ["max-height", "maxh", extraH]]) {
      if (a[k] === undefined) {
        if (scroll && key.startsWith("min")) out.push(`${key}=0`);
        continue;
      }
      use("min-max-size");
      const v = sizeOf(a[k], extra);
      if (v !== "auto") out.push(`${key}=${v}`);
    }
    if (a["aspect-ratio"] !== undefined) {
      use("aspect-ratio");
      out.push(`ar=${Number(a["aspect-ratio"])}`);
    }

    const margin = {};
    for (const side of ["left", "top", "right", "bottom"]) {
      const v = a[`margin-${side}`];
      margin[side] = 0;
      if (v === undefined) continue;
      if (v === "auto") use("auto-margin");
      else if (px(v) !== null) margin[side] = px(v);
      else use("percent-margin");
    }
    const ms = rtl ? [margin.right, margin.top, margin.left, margin.bottom] : [margin.left, margin.top, margin.right, margin.bottom];
    if (ms.some((v) => v !== 0)) out.push(`m=${ms.join(",")}`);
    const ps = rtl ? [pad.right, pad.top, pad.left, pad.bottom] : [pad.left, pad.top, pad.right, pad.bottom];
    if (ps.some((v) => v !== 0)) out.push(`p=${ps.join(",")}`);

    for (const k of ["overflow-x", "overflow-y"]) {
      const v = a[k];
      if (v === undefined || v === "visible" || v === "clip") continue;
      if (v === "hidden") use("overflow-hidden");
      else if (Number(a["scrollbar-width"] || 0) > 0) use("scrollbar-gutter");
      else use("overflow-hidden");
    }

    lines.push(`n ${parentIndex} ${out.join(" ")}`.trimEnd());
    expects.push(exp);
    elements.forEach((c, k) => walk(c, index, el, exp.children[k]));
  }

  walk(input, -1, null, expected);
  const frames = expects.map((e) => ["x", "y", "width", "height"].map((k) => Number(e.attrs[k])));
  const vw = px(viewport.width), vh = px(viewport.height);
  const id = `${group}/${name}`;
  return {
    meta: { id, group, fixture, variant, uses: [...uses].sort(), missing: [...missing].sort(), nodes: lines.length },
    block: missing.size
      ? null
      : [`test ${id} ${vw ?? "max"} ${vh ?? "max"} ${rtl ? 1 : 0} ${rounding ? 1 : 0}`, ...lines, ...frames.map((f) => `e ${f.join(" ")}`), "end"].join("\n"),
  };
}

const metas = [], blocks = [];
for (const group of groups) {
  const dir = join(xmlRoot, group);
  for (const f of readdirSync(dir).sort()) {
    if (!f.endsWith(".xml")) continue;
    const { meta, block } = translateTest(group, f, readFileSync(join(dir, f), "utf8"));
    metas.push(meta);
    if (block) blocks.push(block);
  }
}
writeFileSync(join(outDir, "tests.jsonl"), metas.map((m) => JSON.stringify(m)).join("\n") + "\n");
writeFileSync(join(outDir, "fixtures.txt"), blocks.join("\n") + "\n");
writeFileSync(join(outDir, "features.json"), JSON.stringify(FEATURES, null, 1) + "\n");
console.log(`${metas.length} tests, ${blocks.length} expressible`);
