import difflib
import os
import re
import subprocess
import time

BIN = os.environ["RM_BIN"]
SCALE = float(os.environ.get("RM_SCALE", "1"))
LIST_WIDTH = 390


def run(*args):
    return subprocess.run([str(a) for a in args], check=True, capture_output=True, text=True).stdout


def shot(path):
    run("screencapture", "-x", path)
    return path


def norm(text):
    return re.sub(r"[^a-z0-9]", "", text.lower().replace("l", "i"))


def texts(png, find=None):
    found = []
    for row in run(f"{BIN}/rmocr", png, *([find] if find else [])).splitlines():
        head, _, text = row.partition("\t")
        kind, x, y, w, h = head.split()
        found.append({"kind": kind, "x": round(int(x) / SCALE), "y": round(int(y) / SCALE), "w": round(int(w) / SCALE), "h": round(int(h) / SCALE), "text": text})
    return found


def window():
    done = subprocess.run([f"{BIN}/rminput", "window", "SimpleX"], capture_output=True, text=True)
    return tuple(int(v) for v in done.stdout.split()) if done.returncode == 0 else None


def list_right():
    w = window()
    return (w[0] if w else 0) + LIST_WIDTH


def neutral_x():
    w = window()
    screen_w = int(run(f"{BIN}/rminput", "screen").split()[0])
    right = w[0] + w[2] if w else screen_w - 20
    return right + 20 if right + 20 < screen_w else right - 8


def pane_centre():
    w = window()
    left = list_right()
    return (left + (w[0] + w[2] - left) // 2, w[1] + w[3] // 2) if w else (900, 400)


def find(text, png, pane=None, bottom=False, loose=True):
    target = norm(text)
    lines = sorted((t for t in texts(png) if t["kind"] == "LINE"), key=lambda t: t["y"], reverse=bottom)
    if pane == "left":
        lines = [t for t in lines if t["x"] < list_right()]
    elif pane == "right":
        lines = [t for t in lines if t["x"] >= list_right()]
    exact = [t for t in lines if norm(t["text"]) == target]
    starts = [t for t in lines if norm(t["text"]).startswith(target)]
    contains = [t for t in lines if target in norm(t["text"])] if loose else []
    close = sorted(((difflib.SequenceMatcher(None, norm(t["text"]), target).ratio(), t) for t in lines if len(target) >= (10 if loose else 6)), key=lambda rt: -rt[0])
    similar = [t for ratio, t in close[:1] if ratio >= (0.7 if loose else 0.75)]
    return (exact or starts or contains or similar or [None])[0]


def wait(text, secs, shots, pane=None, bottom=False, loose=True):
    deadline = time.time() + secs
    while True:
        png = shot(os.path.join(shots, "wait.png"))
        hit = find(text, png, pane, bottom, loose)
        if hit or time.time() > deadline:
            return hit
        time.sleep(1)


def move(x, y):
    run(f"{BIN}/rminput", "move", x, y)


def click(x, y, hold_ms=80):
    run(f"{BIN}/rminput", "click", x, y, hold_ms)


def scroll(x, y, lines):
    run(f"{BIN}/rminput", "scroll", x, y, lines)


older = None


def older_sign(tmp):
    global older
    if older is None:
        x, y = pane_centre()
        right = list_right()

        def positions(name):
            return {t["text"]: t["y"] for t in texts(shot(os.path.join(tmp, name))) if t["kind"] == "LINE" and t["x"] >= right}

        before = positions("scroll-before.png")
        scroll(x, y, 5)
        time.sleep(1)
        after = positions("scroll-after.png")
        scroll(x, y, -5)
        moved = sorted(after[k] - before[k] for k in before if k in after)
        older = 1 if moved and moved[len(moved) // 2] > 0 else -1
        print(f"{time.strftime('%H:%M:%S')} scroll calibration: {len(moved)} lines moved by median {moved[len(moved) // 2] if moved else None}, older content at sign {older}", flush=True)
    return older


def key(name, cmd=False):
    run(f"{BIN}/rminput", "key", name, *(["cmd"] if cmd else []))


def type_text(text):
    run(f"{BIN}/rminput", "type", text)


def copy(text):
    subprocess.run(["pbcopy"], input=text, text=True, check=True)
