import re
import sys

CHECK = [
    "global.get $__budget",
    "i32.const 1",
    "i32.sub",
    "global.set $__budget",
    "global.get $__budget",
    "i32.const 0",
    "i32.lt_s",
    "if",
    "call $__check",
    "global.set $__budget",
    "end",
]


def balance(line):
    return line.count("(") - line.count(")")


def instrument(lines):
    out, loops, functions, pending = [], 0, 0, None
    for line in lines:
        stripped = line.lstrip()
        if pending is not None:
            if stripped.startswith("(local"):
                out.append(line)
                if balance(line) < 0:
                    pending = None
                continue
            out.extend(pending + check for check in CHECK)
            functions += 1
            pending = None
        out.append(line)
        if re.match(r"loop\b", stripped):
            indent = line[: len(line) - len(stripped)] + "  "
            out.extend(indent + check for check in CHECK)
            loops += 1
        elif stripped.startswith("(func ") and balance(line) > 0:
            pending = line[: len(line) - len(stripped)] + "  "
    return out, loops, functions


def last_index(lines, prefix):
    return max(i for i, line in enumerate(lines) if line.startswith(prefix))


def main():
    source, target = sys.argv[1:]
    text = open(source).read()
    if re.search(r"\$__(budget|check)\b", text):
        sys.exit("the module already names $__budget or $__check")
    lines, loops, functions = instrument(text.split("\n"))
    lines.insert(last_index(lines, "  (import ") + 1, '  (import "env" "budget" (func $__check (result i32)))')
    lines.insert(last_index(lines, "  (global ") + 1, "  (global $__budget (mut i32) (i32.const 0))")
    open(target, "w").write("\n".join(lines))
    print(f"budget checks at {loops} loop headers and {functions} function entries")


main()
