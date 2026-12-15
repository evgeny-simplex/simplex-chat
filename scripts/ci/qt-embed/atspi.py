#!/usr/bin/env python3

# Reads the accessibility bus as Orca does, with pyatspi.
#   atspi.py tree             print every application's tree: role, name, states, the text of text objects, process id
#   atspi.py events <seconds> print focus and window events with their source's role and name, for <seconds>
#   atspi.py text <name>      print the text of the object with this name

import sys
import threading

import pyatspi

SHOWN_STATES = {"focused", "focusable", "selected", "active", "selectable", "editable"}


def states(acc):
    try:
        names = (getattr(s, "value_nick", str(s)) for s in acc.getState().getStates())
        return ",".join(sorted(n for n in names if n in SHOWN_STATES))
    except Exception as e:
        return f"error {e}"


def text(acc):
    try:
        t = acc.queryText()
        return t.getText(0, -1)
    except Exception:
        return None


def line(acc):
    try:
        role = acc.getRoleName()
        name = acc.name
    except Exception as e:
        return f"<error {e}>"
    value = text(acc)
    shown = f' text="{value}"' if value is not None and role in ("text", "entry", "editable text") else ""
    return f'{role} "{name}" [{states(acc)}]{shown}'


def walk(acc, depth, out):
    out.write("  " * depth + line(acc) + "\n")
    if depth > 14:
        return
    try:
        count = acc.childCount
    except Exception:
        return
    for i in range(count):
        try:
            child = acc.getChildAtIndex(i)
        except Exception as e:
            out.write("  " * (depth + 1) + f"<child {i}: error {e}>\n")
            continue
        if child is not None:
            walk(child, depth + 1, out)


def tree():
    desktop = pyatspi.Registry.getDesktop(0)
    print(f"desktop: {desktop.childCount} applications")
    for i in range(desktop.childCount):
        app = desktop.getChildAtIndex(i)
        if app is None:
            continue
        try:
            pid = app.get_process_id()
        except Exception:
            pid = "?"
        print(f"application pid {pid}:")
        walk(app, 1, sys.stdout)


def find(acc, name):
    if acc is None:
        return None
    if acc.name == name:
        return acc
    for i in range(acc.childCount):
        found = find(acc.getChildAtIndex(i), name)
        if found is not None:
            return found
    return None


def text_of(name):
    desktop = pyatspi.Registry.getDesktop(0)
    for i in range(desktop.childCount):
        found = find(desktop.getChildAtIndex(i), name)
        if found is not None:
            print(text(found))
            return
    print(f"no object named {name}")
    sys.exit(1)


def events(seconds):
    def listener(event):
        source = event.source
        try:
            role = source.getRoleName()
            name = source.name
        except Exception as e:
            role, name = "?", f"error {e}"
        print(f'{event.type} detail1={event.detail1} {role} "{name}"', flush=True)

    pyatspi.Registry.registerEventListener(listener, "object:state-changed:focused", "window:activate", "window:deactivate", "object:text-changed")
    threading.Timer(seconds, pyatspi.Registry.stop).start()
    pyatspi.Registry.start()


if __name__ == "__main__":
    if sys.argv[1] == "tree":
        tree()
    elif sys.argv[1] == "events":
        events(int(sys.argv[2]))
    elif sys.argv[1] == "text":
        text_of(sys.argv[2])
