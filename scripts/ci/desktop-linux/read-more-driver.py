#!/usr/bin/env python3

import json
import os
import random
import re
import shutil
import subprocess
import sys
import time

MAC = sys.platform == "darwin"
if MAC:
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "desktop-macos"))
    import mui

TRACE, OUT, MINUTES, SESSION, BOARD = sys.argv[1], sys.argv[2], float(sys.argv[3]), sys.argv[4], sys.argv[5]
PANE_X, SCREEN_W, SCREEN_H = 390, 1440, 900
NEUTRAL_X = 1420
TMP = os.path.join(OUT, "tmp")
SHOTS = os.path.join(OUT, "shots")
STUCK = os.path.join(OUT, "stuck")
for d in (TMP, SHOTS, STUCK):
    os.makedirs(d, exist_ok=True)

HOVER = re.compile(r"RM hover offset=\d+ hand=true onReadMore=(\d+)")
PRESS = re.compile(r"RM selection press pos=Offset\(([-\d.]+), ([-\d.]+)\) item=(\S+)")
CLICK = re.compile(r"RM click offset=.* onReadMore=(\S+)$")
INVOKED = re.compile(r"RM readMore item=(\d+) top=\S+ has=true")
UNFOLDED = re.compile(r"RM item=(\d+) ctxReadMore=null")
GESTURE = re.compile(r"RM gesture inst=(\d+) readMore=(\d+) (.*)$")


def log(text):
    print(f"{time.strftime('%H:%M:%S')} {text}", flush=True)


def run(*args):
    subprocess.run(args, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def shot(path):
    if MAC:
        return mui.shot(path)
    run("import", "-window", "root", path)
    return path


def words(png, x0, x1):
    crop = os.path.join(TMP, "crop.png")
    run("convert", png, "-crop", f"{x1 - x0}x{SCREEN_H}+{x0}+0", "+repage", "-colorspace", "Gray", "-depth", "8", "-resize", "200%", "-lat", "60x60-5%", crop)
    run("tesseract", crop, os.path.join(TMP, "words"), "--psm", "11", "tsv")
    found = []
    with open(os.path.join(TMP, "words.tsv")) as f:
        next(f, None)
        for row in f:
            cols = row.rstrip("\n").split("\t")
            if len(cols) < 12 or cols[0] != "5" or not cols[11].strip():
                continue
            left, top, width, height = (int(v) for v in cols[6:10])
            found.append({
                "line": tuple(cols[1:5]), "n": int(cols[5]), "text": cols[11],
                "x": round(x0 + (left + width / 2) / 2), "y": round((top + height / 2) / 2),
            })
    return found


def norm(text):
    return re.sub(r"[^a-z]", "", text.lower())


def read_more(found):
    by_place = {(w["line"], w["n"]): w for w in found}
    return [w for w in found if norm(w["text"]) == "read" and norm(by_place.get((w["line"], w["n"] + 1), {}).get("text", "")).startswith("more")]


def named(found, name):
    return [w for w in found if norm(w["text"]) == norm(name)]


def read_more_targets(png):
    if MAC:
        return [t for t in mui.texts(png, "Read more") if t["kind"] == "FIND" and t["x"] >= mui.list_right()]
    return read_more(words(png, PANE_X, SCREEN_W))


def name_targets(png, name):
    if MAC:
        return [t for t in mui.texts(png) if t["kind"] == "LINE" and t["x"] < mui.list_right() and mui.norm(t["text"]).startswith(mui.norm(name))]
    return named(words(png, 0, PANE_X), name)


def neutral_x():
    return mui.neutral_x() if MAC else NEUTRAL_X


def move(x, y):
    if MAC:
        return mui.move(x, y)
    run("xdotool", "mousemove", "--sync", str(x), str(y))


def click(x, y):
    hold = random.uniform(0.06, 0.16)
    if MAC:
        return mui.click(x, y, round(hold * 1000))
    run("xdotool", "mousedown", "1")
    time.sleep(hold)
    run("xdotool", "mouseup", "1")


def scroll(up, lines):
    if MAC:
        x, y = mui.pane_centre()
        return mui.scroll(x, y, lines * (1 if up else -1) * mui.older_sign(TMP))
    run("xdotool", "mousemove", "--sync", "900", "400", "click", "--repeat", str(lines), "--delay", "50", "4" if up else "5")


def trace_size():
    return os.path.getsize(TRACE)


def trace_lines(start):
    with open(TRACE, "rb") as f:
        f.seek(start)
        return f.read().decode("utf-8", "replace").splitlines()


def found_all(pattern, lines):
    return [m.groups() for m in (pattern.search(line) for line in lines) if m]


def hand_shown(start, secs):
    deadline = time.time() + secs
    while time.time() < deadline:
        hands = found_all(HOVER, trace_lines(start))
        if hands:
            return hands[-1][0]
        time.sleep(0.05)
    return None


def exit_before_press(lines, hand):
    hovered = False
    for line in lines:
        m = HOVER.search(line)
        if m and m.group(1) == hand:
            hovered = True
        elif hovered and f"RM hover exit onReadMore={hand}" in line:
            return True
        elif hovered and PRESS.search(line):
            return False
    return None


def attempt(target, png):
    move(neutral_x(), target["y"])
    time.sleep(0.3)
    start = trace_size()
    move(target["x"], target["y"])
    hand = hand_shown(start, 1.2)
    if hand is not None:
        time.sleep(random.uniform(0.1, 0.3))
        click(target["x"], target["y"])
        time.sleep(2.0)
    lines = trace_lines(start)
    invoked = [g[0] for g in found_all(INVOKED, lines)]
    unfolded = [g[0] for g in found_all(UNFOLDED, lines)]
    gestures = found_all(GESTURE, lines)
    return {
        "at": [target["x"], target["y"]], "shot": png, "start": start, "end": trace_size(),
        "hand": [g[0] for g in found_all(HOVER, lines)],
        "clicked": hand is not None,
        "exit_before_press": exit_before_press(lines, hand) if hand is not None else None,
        "down": sum(" down pos=" in line and f"readMore={hand} " in line for line in lines) if hand is not None else 0,
        "press": [g[2] for g in found_all(PRESS, lines)],
        "click": [g[0] for g in found_all(CLICK, lines)],
        "invoked": invoked, "unfolded": unfolded,
        "opened": any(i in unfolded for i in invoked),
        "gesture": [f"inst={g[0]} readMore={g[1]} {g[2]}" for g in gestures][-16:],
    }


def near(target, png):
    targets = read_more_targets(png)
    close = [t for t in targets if abs(t["y"] - target["y"]) < 150 and abs(t["x"] - target["x"]) < 40]
    return min(close, key=lambda t: abs(t["y"] - target["y"])) if close else None


def open_chat(name):
    for _ in range(3):
        png = shot(os.path.join(TMP, "list.png"))
        hits = name_targets(png, name)
        if not hits:
            log(f"chat {name} not found in the chat list")
            return False
        move(hits[0]["x"], hits[0]["y"])
        click(hits[0]["x"], hits[0]["y"])
        time.sleep(2.5)
        if not MAC or mui.find(name, shot(os.path.join(TMP, "opened.png")), pane="right"):
            return True
        log(f"chat {name} is not open after the click, the chat list moved")
    return False


def app_running():
    if MAC:
        return mui.window() is not None
    return subprocess.run(["xdotool", "search", "--onlyvisible", "--name", "^SimpleX$"], stdout=subprocess.DEVNULL).returncode == 0


def save_stuck(name, record):
    folder = os.path.join(STUCK, name)
    os.makedirs(folder, exist_ok=True)
    for k, a in enumerate(record["attempts"]):
        shutil.copy(a["shot"], os.path.join(folder, f"attempt-{k + 1}-before.png"))
    shot(os.path.join(folder, "after.png"))
    start = max(0, record["attempts"][0]["start"] - 100_000)
    with open(TRACE, "rb") as src, open(os.path.join(folder, "trace.log"), "wb") as dst:
        src.seek(start)
        dst.write(src.read())
    with open(os.path.join(folder, "record.json"), "w") as f:
        json.dump(record, f, indent=1)


def main():
    results = open(os.path.join(OUT, "results.jsonl"), "a")
    counts = {"opened": 0, "opened on a repeat": 0, "no hand": 0, "not opened": 0, "stuck": 0, "none": 0}
    open_chat(SESSION)
    deadline = time.time() + MINUTES * 60
    i = 0
    stuck = 0
    nothing = 0
    while time.time() < deadline:
        i += 1
        if i % 20 == 0 and not app_running():
            log("the app window is gone")
            break
        if i % 15 == 0:
            open_chat(BOARD)
            time.sleep(3)
            open_chat(SESSION)
        if i % 9 == 4:
            scroll(up=True, lines=4)
            time.sleep(1.5)
        if i % 9 == 8:
            scroll(up=False, lines=30)
            time.sleep(1.5)
        png = shot(os.path.join(TMP, f"iter-{i % 4}.png"))
        if i % 25 == 1:
            shutil.copy(png, os.path.join(SHOTS, f"iter-{i:04d}.png"))
        targets = read_more_targets(png)
        if not targets:
            counts["none"] += 1
            nothing += 1
            if nothing % 6 == 0:
                scroll(up=False, lines=100)
            else:
                scroll(up=True, lines=5)
            time.sleep(1)
            continue
        nothing = 0
        target = random.choice(targets)
        first = attempt(target, png)
        record = {"i": i, "time": time.strftime("%H:%M:%S"), "attempts": [first]}
        if not first["clicked"]:
            kind = "no hand"
        elif first["opened"]:
            kind = "opened"
        else:
            kind = "not opened"
            same = 0
            for k in range(2):
                again_png = shot(os.path.join(TMP, f"again-{k}.png"))
                again = near(target, again_png)
                if again is None:
                    break
                a = attempt(again, again_png)
                record["attempts"].append(a)
                if a["opened"]:
                    kind = "opened on a repeat"
                    break
                if a["clicked"] and a["hand"][-1:] == first["hand"][-1:]:
                    same += 1
            if kind == "not opened" and same == 2:
                kind = "stuck"
                stuck += 1
                save_stuck(f"{stuck:02d}", record)
            elif kind == "not opened":
                save_stuck(f"not-opened-{i:04d}", record)
        record["kind"] = kind
        counts[kind] += 1
        results.write(json.dumps(record) + "\n")
        results.flush()
        log(f"{i}: {kind} at {target['x']},{target['y']} press={first['press']} hand={first['hand']} exit={first['exit_before_press']} down={first['down']} invoked={first['invoked']} unfolded={first['unfolded']}")
        time.sleep(1)
    summary = f"iterations {i}, " + ", ".join(f"{k}: {v}" for k, v in counts.items())
    log(summary)
    with open(os.path.join(OUT, "summary.txt"), "w") as f:
        f.write(summary + "\n")


main()
