import re
import sys

CHECK = ["i32.const 1", "i32.sub", "local.tee $__left", "i32.const 0", "i32.lt_s", "if", "  call $__check", "  local.set $__left", "end"]
STORE = ["local.get $__left", "global.set $__budget"]
LOAD = ["global.get $__budget", "local.set $__left"]
CALLS = {"call", "return_call"}
INDIRECT = {"call_indirect", "return_call_indirect"}
UNSUPPORTED = {"try", "try_table", "catch", "catch_all", "delegate", "throw", "throw_ref", "rethrow", "call_ref", "return_call_ref"}


def balance(line):
    return line.count("(") - line.count(")")


def words_of(line):
    return line.strip().rstrip(")").split()


class Function:
    def __init__(self, name, start):
        self.name, self.start, self.end = name, start, start
        self.loops, self.callees, self.indirect = False, set(), False


def parse(lines):
    functions, table, depth, current, elem = {}, set(), 0, None, 0
    for i, line in enumerate(lines):
        stripped = line.lstrip()
        if elem or (current is None and stripped.startswith("(elem")):
            table.update(re.findall(r"\$[^\s()]+", line))
            elem += balance(line)
            continue
        if current is None:
            if stripped.startswith("(func ") and balance(line) > 0:
                current = Function(stripped.split()[1], i)
                depth = balance(line)
            else:
                table.update(re.findall(r"ref\.func (\$[^\s()]+)", line))
            continue
        depth += balance(line)
        words = words_of(line)
        word = words[0] if words else ""
        if word in UNSUPPORTED:
            sys.exit(f"budget.py does not count work across `{word}`")
        if word == "loop":
            current.loops = True
        elif word in CALLS:
            current.callees.add(words[1])
        elif word in INDIRECT:
            current.indirect = True
        elif word == "ref.func":
            table.add(words[1])
        if depth == 0:
            current.end = i
            functions[current.name] = current
            current = None
    return functions, table & functions.keys()


def successors(function, table):
    return function.callees | (table if function.indirect else set())


def components(functions, table):
    index, low, stack, on_stack, order = {}, {}, [], set(), []

    def visit(root):
        work = [(root, iter(sorted(successors(functions[root], table) & functions.keys())))]
        index[root] = low[root] = len(index)
        stack.append(root)
        on_stack.add(root)
        while work:
            name, edges = work[-1]
            for target in edges:
                if target not in index:
                    index[target] = low[target] = len(index)
                    stack.append(target)
                    on_stack.add(target)
                    work.append((target, iter(sorted(successors(functions[target], table) & functions.keys()))))
                    break
                if target in on_stack:
                    low[name] = min(low[name], index[target])
            else:
                work.pop()
                if work:
                    low[work[-1][0]] = min(low[work[-1][0]], low[name])
                if low[name] == index[name]:
                    component = []
                    while True:
                        member = stack.pop()
                        on_stack.discard(member)
                        component.append(member)
                        if member == name:
                            break
                    order.append(component)

    for name in sorted(functions):
        if name not in index:
            visit(name)
    return order


def analyse(functions, table):
    recursive, counted, touches = set(), set(), {}
    for component in components(functions, table):
        cycle = len(component) > 1 or component[0] in successors(functions[component[0]], table)
        if cycle:
            recursive.update(component)
        own = cycle or any(functions[name].loops for name in component)
        reached = any(touches.get(target, False) for name in component for target in successors(functions[name], table) - set(component))
        for name in component:
            if cycle or functions[name].loops:
                counted.add(name)
            touches[name] = own or reached
    return recursive, counted, touches


class Counts:
    def __init__(self):
        self.functions = self.entries = self.loops = self.calls = self.exits = 0


def instrument(lines, functions, recursive, counted, touches, table_touches, counts):
    out, at = [], 0
    for name in sorted(counted, key=lambda n: functions[n].start):
        function = functions[name]
        out.extend(lines[at : function.start + 1])
        body = lines[function.start + 1 : function.end + 1]
        indent = lines[function.start][: len(lines[function.start]) - len(lines[function.start].lstrip())] + "  "
        locals_end = 0
        while locals_end < len(body) - 1 and body[locals_end].lstrip().startswith("(local"):
            locals_end += 1
        out.extend(body[:locals_end])
        out.append(indent + "(local $__left i32)")
        out.extend(indent + l for l in LOAD)
        counts.functions += 1
        if name in recursive:
            out.extend(indent + l for l in ["local.get $__left"] + CHECK)
            counts.entries += 1
        for j, line in enumerate(body[locals_end:]):
            out.extend(body_line(line, j == len(body) - locals_end - 1, touches, table_touches, counts))
        at = function.end + 1
    out.extend(lines[at:])
    return out


def body_line(line, last, touches, table_touches, counts):
    indent = line[: len(line) - len(line.lstrip())]
    text = line.strip()[:-1].rstrip() if last else line.strip()
    words = text.split()
    word = words[0] if words else ""
    out = []

    def emit(lines):
        out.extend(indent + l for l in lines)

    reaches = (word in CALLS and touches.get(words[1], False)) or (word in INDIRECT and table_touches)
    if reaches and word.startswith("return_call"):
        emit(STORE)
        emit([text])
        counts.calls += 1
    elif reaches:
        emit(STORE)
        emit([text])
        emit(LOAD)
        counts.calls += 1
    elif word == "return" or word.startswith("return_call") or (word in ("br", "br_if", "br_table") and any(w.isdigit() for w in words[1:])):
        emit(STORE)
        emit([text])
        counts.exits += 1
    elif text:
        emit([text])
        if word == "loop":
            emit(["local.get $__left"] + CHECK)
            counts.loops += 1
    if last:
        emit(STORE)
        out.append(indent + ")")
    return out


def last_index(lines, prefix):
    return max(i for i, line in enumerate(lines) if line.startswith(prefix))


def main():
    source, target = sys.argv[1:]
    text = open(source).read()
    if re.search(r"\$__(budget|check|left)\b", text):
        sys.exit("the module already names $__budget, $__check or $__left")
    lines = text.split("\n")
    functions, table = parse(lines)
    recursive, counted, touches = analyse(functions, table)
    counts = Counts()
    lines = instrument(lines, functions, recursive, counted, touches, any(touches[name] for name in table), counts)
    lines.insert(last_index(lines, "  (import ") + 1, '  (import "env" "budget" (func $__check (result i32)))')
    lines.insert(last_index(lines, "  (global ") + 1, "  (global $__budget (mut i32) (i32.const 0))")
    lines.insert(last_index(lines, "  (global ") + 1, '  (export "budget" (global $__budget))')
    open(target, "w").write("\n".join(lines))
    print(
        f"{len(functions)} functions, {len(table)} in the table, {len(recursive)} recursive; the counter in {counts.functions}, "
        f"checks at {counts.entries} entries and {counts.loops} loop headers, stored around {counts.calls} calls and before {counts.exits} exits"
    )


main()
