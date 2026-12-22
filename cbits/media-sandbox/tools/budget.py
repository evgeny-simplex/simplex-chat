import re
import sys

CHECK = ["i32.const 1", "i32.sub", "local.tee $__left", "i32.const 0", "i32.lt_s", "if", "  call $__check", "  local.set $__left", "end"]
ENTRY = ["global.get $__budget"] + CHECK
LOOP = ["local.get $__left"] + CHECK
STORE = ["local.get $__left", "global.set $__budget"]
LOAD = ["global.get $__budget", "local.set $__left"]
UNSUPPORTED = {"try", "try_table", "catch", "catch_all", "delegate", "throw", "throw_ref", "rethrow", "call_ref", "return_call_ref"}


def balance(line):
    return line.count("(") - line.count(")")


class Counts:
    def __init__(self):
        self.functions = self.loops = self.calls = self.exits = 0


def body_line(line, last, counts):
    indent = line[: len(line) - len(line.lstrip())]
    text = line.strip()[:-1].rstrip() if last else line.strip()
    words = text.split()
    word = words[0] if words else ""
    out = []

    def emit(lines):
        out.extend(indent + l for l in lines)

    if word in UNSUPPORTED:
        sys.exit(f"budget.py does not count work across `{word}`")
    if word in ("call", "call_indirect"):
        emit(STORE)
        emit([text])
        emit(LOAD)
        counts.calls += 1
    elif word in ("return", "return_call", "return_call_indirect") or (
        word in ("br", "br_if", "br_table") and any(w.isdigit() for w in words[1:])
    ):
        emit(STORE)
        emit([text])
        counts.exits += 1
    elif text:
        emit([text])
        if word == "loop":
            emit(LOOP)
            counts.loops += 1
    if last:
        emit(STORE)
        out.append(indent + ")")
    return out


def instrument(lines):
    out, counts = [], Counts()
    open_parens, entry = 0, None
    for line in lines:
        stripped = line.lstrip()
        if open_parens == 0:
            out.append(line)
            if stripped.startswith("(func ") and balance(line) > 0:
                open_parens = balance(line)
                entry = line[: len(line) - len(stripped)] + "  "
            continue
        if entry is not None:
            if stripped.startswith("(local"):
                out.append(line)
                open_parens += balance(line)
                if open_parens == 0:
                    entry = None
                continue
            out.append(entry + "(local $__left i32)")
            out.extend(entry + l for l in ENTRY)
            counts.functions += 1
            entry = None
        open_parens += balance(line)
        out.extend(body_line(line, open_parens == 0, counts))
    return out, counts


def last_index(lines, prefix):
    return max(i for i, line in enumerate(lines) if line.startswith(prefix))


def main():
    source, target = sys.argv[1:]
    text = open(source).read()
    if re.search(r"\$__(budget|check|left)\b", text):
        sys.exit("the module already names $__budget, $__check or $__left")
    lines, counts = instrument(text.split("\n"))
    lines.insert(last_index(lines, "  (import ") + 1, '  (import "env" "budget" (func $__check (result i32)))')
    lines.insert(last_index(lines, "  (global ") + 1, "  (global $__budget (mut i32) (i32.const 0))")
    open(target, "w").write("\n".join(lines))
    print(
        f"budget checks at {counts.loops} loop headers and {counts.functions} function entries; "
        f"the counter stored around {counts.calls} calls and before {counts.exits} exits"
    )


main()
