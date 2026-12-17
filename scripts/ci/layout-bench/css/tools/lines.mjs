import { readFileSync } from "node:fs";

function scan(text) {
  const code = new Array(text.split("\n").length).fill(false);
  const tokens = [];
  let line = 0, i = 0, depth = 0;
  const n = text.length;
  const mark = () => (code[line] = true);
  while (i < n) {
    const c = text[i], d = text[i + 1];
    if (c === "\n") {
      line++;
      i++;
    } else if (c === "/" && d === "/") {
      while (i < n && text[i] !== "\n") i++;
    } else if (c === "/" && d === "*") {
      let nest = 1;
      i += 2;
      while (i < n && nest > 0) {
        if (text[i] === "\n") line++;
        if (text[i] === "/" && text[i + 1] === "*") {
          nest++;
          i += 2;
        } else if (text[i] === "*" && text[i + 1] === "/") {
          nest--;
          i += 2;
        } else i++;
      }
    } else if (c === "r" && /^#*"/.test(text.slice(i + 1, i + 20)) && !/[A-Za-z0-9_]/.test(text[i - 1] ?? "")) {
      const hashes = /^#*/.exec(text.slice(i + 1))[0].length;
      const close = '"' + "#".repeat(hashes);
      mark();
      i += 2 + hashes;
      while (i < n && text.slice(i, i + close.length) !== close) {
        if (text[i] === "\n") {
          line++;
          mark();
        }
        i++;
      }
      i += close.length;
    } else if (c === '"') {
      mark();
      i++;
      while (i < n && text[i] !== '"') {
        if (text[i] === "\\") i++;
        else if (text[i] === "\n") {
          line++;
          mark();
        }
        i++;
      }
      i++;
    } else if (c === "'" && /^'(\\(x..|u\{[0-9a-fA-F]+\}|.)|[^\\'\n])'/.test(text.slice(i, i + 12))) {
      mark();
      i += /^'(\\(x..|u\{[0-9a-fA-F]+\}|.)|[^\\'\n])'/.exec(text.slice(i, i + 12))[0].length;
    } else if (/\s/.test(c)) {
      i++;
    } else {
      mark();
      if (c === "{") depth++;
      if (c === "}") depth--;
      tokens.push({ c, i, line, depth });
      i++;
    }
  }
  return { code, tokens };
}

function testLines(text, tokens) {
  const excluded = new Set();
  for (let t = 0; t < tokens.length; t++) {
    if (tokens[t].c !== "#" || !text.slice(tokens[t].i, tokens[t].i + 40).replace(/\s+/g, "").startsWith("#[cfg(test)]")) continue;
    let k = t;
    while (tokens[k].c !== "]") k++;
    while (k < tokens.length && tokens[k].c !== ";" && tokens[k].c !== "{") k++;
    let end = tokens[k].line;
    if (tokens[k].c === "{") {
      const open = tokens[k].depth;
      while (!(tokens[k].c === "}" && tokens[k].depth === open - 1)) k++;
      end = tokens[k].line;
    }
    for (let l = tokens[t].line; l <= end; l++) excluded.add(l);
  }
  return excluded;
}

function importLines(text) {
  const lines = new Set();
  for (const m of text.matchAll(/^[ \t]*(pub(\([^)]*\))?[ \t]+)?(use\b[^;{]*(\{[^;]*?\}[^;{]*)?|mod\s+\w+\s*);/gm)) {
    const first = text.slice(0, m.index).split("\n").length - 1;
    for (let l = first; l < first + m[0].split("\n").length; l++) lines.add(l);
  }
  return lines;
}

function count(path, from, to) {
  const text = readFileSync(path, "utf8");
  const { code, tokens } = scan(text);
  const tests = testLines(text, tokens), imports = importLines(text), lines = text.split("\n");
  const r = { counted: 0, imports: 0, debug: 0, tests: 0, all: 0 };
  for (let l = from - 1; l < Math.min(to, code.length); l++) {
    if (!code[l]) continue;
    r.all++;
    if (tests.has(l)) r.tests++;
    else if (/debug_log!|NODE_LOGGER/.test(lines[l])) r.debug++;
    else if (imports.has(l)) r.imports++;
    else r.counted++;
  }
  return r;
}

const total = { counted: 0, imports: 0, debug: 0, tests: 0, all: 0 };
console.log("counted\timports\tdebug\ttests\tall\tfile");
for (const arg of process.argv.slice(2)) {
  const [, path, from, to] = /^(.*?)(?::(\d+)-(\d+))?$/.exec(arg);
  const r = count(path, from ? Number(from) : 1, to ? Number(to) : Infinity);
  for (const k of Object.keys(total)) total[k] += r[k];
  console.log(`${Object.values(r).join("\t")}\t${arg}`);
}
console.log(`${Object.values(total).join("\t")}\ttotal`);
