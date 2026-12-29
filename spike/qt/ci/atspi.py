#!/usr/bin/env python3

import re
import sys
import time

APP = "simplex_qt_spike"


def application():
    desktop = pyatspi.Registry.getDesktop(0)
    names = []
    for i in range(desktop.childCount):
        a = desktop.getChildAtIndex(i)
        if a is None:
            continue
        names.append(a.name)
        if a.name == APP:
            return a
    print(f"no application {APP} among {names}")
    sys.exit(1)


def actions(acc):
    try:
        a = acc.queryAction()
        return [a.getName(i) for i in range(a.nActions)]
    except Exception:
        return []


def states(acc):
    try:
        return ",".join(sorted(pyatspi.stateToString(s) for s in acc.getState().getStates()))
    except Exception as e:
        return f"error {e}"


def showing(acc):
    try:
        return acc.getState().contains(pyatspi.STATE_SHOWING)
    except Exception:
        return False


def walk(acc, depth, out):
    try:
        out.append("  " * depth + f'{acc.getRoleName()} "{acc.name}" [{states(acc)}] actions={actions(acc)}')
        count = acc.childCount
    except Exception as e:
        out.append("  " * depth + f"<error {e}>")
        return
    if depth > 12:
        return
    for i in range(count):
        try:
            child = acc.getChildAtIndex(i)
        except Exception as e:
            out.append("  " * (depth + 1) + f"<child {i}: error {e}>")
            continue
        if child is not None:
            walk(child, depth + 1, out)


def items(acc, found):
    try:
        if acc.getRoleName() == "list item":
            found.append(acc)
        for i in range(acc.childCount):
            child = acc.getChildAtIndex(i)
            if child is not None:
                items(child, found)
    except Exception:
        pass
    return found


def tree():
    app = application()
    out = []
    walk(app, 0, out)
    print("\n".join(out))
    rows = items(app, [])
    print(f"list items {len(rows)}, showing {sum(1 for r in rows if showing(r))}, with actions {sum(1 for r in rows if actions(r))}")


def act(name, index):
    rows = [r for r in items(application(), []) if showing(r)]
    row = rows[index]
    a = row.queryAction()
    names = [a.getName(i) for i in range(a.nActions)]
    print(f'row "{row.name}": actions {names}; {name}: {a.doAction(names.index(name))}')


def by_role(acc, roles, found):
    try:
        if acc.getRoleName() in roles:
            found.append(acc)
        for i in range(acc.childCount):
            child = acc.getChildAtIndex(i)
            if child is not None:
                by_role(child, roles, found)
    except Exception:
        pass
    return found


def menu(name):
    app = application()
    for m in by_role(app, ("menu", "popup menu"), []):
        print(f'{m.getRoleName()} "{m.name}" [{states(m)}] children {m.childCount}')
    entries = by_role(app, ("menu item",), [])
    for e in entries:
        print(f'  menu item "{e.name}" [{states(e)}] actions={actions(e)}')
    target = [e for e in entries if e.name == name]
    if not target:
        print(f"menu items {len(entries)}; no item {name}")
        return
    a = target[0].queryAction()
    print(f'menu items {len(entries)}: {[e.name for e in entries]}; {name} by action "{a.getName(0)}": {a.doAction(0)}')


def listen(seconds):
    from gi.repository import GLib

    def focused(event):
        if event.detail1 == 1:
            try:
                print(f'{time.monotonic():.3f} focused {event.source.getRoleName()} "{event.source.name}"', flush=True)
            except Exception as e:
                print(f"{time.monotonic():.3f} focused <error {e}>", flush=True)

    pyatspi.Registry.registerEventListener(focused, "object:state-changed:focused")
    GLib.timeout_add_seconds(seconds, lambda: pyatspi.Registry.stop())
    pyatspi.Registry.start()


def check(stream, events):
    focus = []
    with open(events, encoding="utf-8") as f:
        for line in f:
            m = re.match(r'([0-9.]+) focused (.*)', line.strip())
            if m:
                focus.append((float(m.group(1)), m.group(2)))
    steps = []
    with open(stream, encoding="utf-8") as f:
        for line in f:
            m = re.match(r'([0-9.]+) context menu opened by (.+?) on row', line)
            if m:
                how = m.group(2)
                steps.append((float(m.group(1)), f"opening by {how}", 'popup menu "Actions"' if how == "the right button" else 'menu item "Pin"'))
            m = re.match(r'([0-9.]+) context menu after Down: ', line)
            if m:
                steps.append((float(m.group(1)) - 0.3, "Down", 'menu item "Mark read"'))
    missing = 0
    for t, step, expected in steps:
        seen = [(s - t, name) for s, name in focus if -0.2 <= s - t <= 0.5]
        found = [d for d, name in seen if name == expected]
        print(f"{step} at {t:.3f}: focus events {[f'{name} {d * 1000:+.0f} ms' for d, name in seen]}; {expected}: {'yes' if found else 'no'}")
        missing += 0 if found else 1
    print(f"menu steps {len(steps)}, without the expected focus event {missing}")
    return 1 if missing or not steps else 0


if __name__ == "__main__":
    command = sys.argv[1]
    if command == "check":
        sys.exit(check(sys.argv[2], sys.argv[3]))
    import pyatspi
    if command == "tree":
        tree()
    elif command == "act":
        act(sys.argv[2], int(sys.argv[3]))
    elif command == "menu":
        menu(sys.argv[2])
    elif command == "listen":
        listen(int(sys.argv[2]))
