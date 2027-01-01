#!/usr/bin/env python3

import os
import sys
import time

import mui

OUT, BOT = sys.argv[1], sys.argv[2]
SHOTS = os.path.join(OUT, "ui")
os.makedirs(SHOTS, exist_ok=True)
count = 0


def log(text):
    print(f"{time.strftime('%H:%M:%S')} {text}", flush=True)


def shot(name):
    global count
    count += 1
    path = mui.shot(os.path.join(SHOTS, f"{count:02d}-{name}.png"))
    with open(path[:-4] + ".txt", "w") as f:
        f.write("\n".join(f"{t['x']},{t['y']} {t['text']}" for t in mui.texts(path) if t["kind"] == "LINE"))
    log(f"shot {os.path.basename(path)}")


def wait(text, secs=30, pane=None, bottom=False, loose=True):
    hit = mui.wait(text, secs, SHOTS, pane, bottom, loose)
    if hit is None:
        shot("failed-" + "".join(c for c in text if c.isalnum()))
        sys.exit(f"error: no \"{text}\" on screen after {secs} s")
    log(f"wait \"{text}\": at {hit['x']},{hit['y']} \"{hit['text']}\"")
    return hit


def click(text, secs=30, pane=None, bottom=False, loose=True):
    hit = wait(text, secs, pane, bottom, loose)
    mui.move(hit["x"], hit["y"])
    time.sleep(0.3)
    mui.click(hit["x"], hit["y"])
    log(f"click \"{text}\" at {hit['x']},{hit['y']}")
    time.sleep(1)


def bot_flag(name, secs):
    path = os.path.join(BOT, name)
    deadline = time.time() + secs
    while not os.path.exists(path):
        if time.time() > deadline:
            shot(f"no-{name}")
            sys.exit(f"error: no {name} from the bot after {secs} s")
        time.sleep(2)
    with open(path) as f:
        return f.read()


deadline = time.time() + 180
while mui.window() is None:
    if time.time() > deadline:
        shot("no-window")
        sys.exit("error: no app window after 180 s")
    time.sleep(1)
x, y, w, h = mui.window()
log(f"app window at {x},{y} {w}x{h}")
mui.click(x + w // 2, y + 12)
click("Create your profile", 180)
wait("Create profile")
click("Enter profile name")
mui.type_text("citester")
shot("profile-name")
click("Create profile", bottom=True)
click("Use random passphrase", 60)
click("OK", 10)
shot("your-network")
click("Continue", 60)
click("Accept", 30)
wait("Talk to someone", 60)
shot("chat-list")

link = bot_flag("address", 300)
mui.copy(link)
click("Connect via link or QR code")
click("Tap to paste link")
log("pasted the bot's address from the clipboard")
click("Open new chat", 120)
time.sleep(3)
shot("bot-chat")
click("Connect", 60, pane="right")
click("Send request without message", 30)
bot_flag("connected", 300)
mui.key("escape")
mui.key("escape")
shot("bot-connected")
bot_flag("invited", 120)
def join():
    title = wait("Join group")
    lines = [t for t in mui.texts(mui.shot(os.path.join(SHOTS, "wait.png"))) if t["kind"] == "LINE"]
    button = next((t for t in lines if mui.norm(t["text"]) == mui.norm("Join")), None)
    delete = next((t for t in lines if mui.norm(t["text"]) == mui.norm("Delete")), None)
    if button is None and delete is None:
        shot("failed-join")
        sys.exit("error: no \"Join\" or \"Delete\" in the alert")
    x, y = (button["x"], button["y"]) if button else (2 * title["x"] - delete["x"], delete["y"])
    mui.move(x, y)
    time.sleep(0.3)
    mui.click(x, y)
    log(f"click \"Join\" at {x},{y}{'' if button else ' across from Delete'}")
    time.sleep(1)


for group in ("1 · worksession", "mainboard"):
    for _ in range(5):
        click(group, 120, pane="left", loose=False)
        if mui.wait("Join group", 6, SHOTS):
            break
        log(f"no \"Join group\" after the click on {group}, the chat list moved")
    shot(f"join-{group}")
    join()
    time.sleep(3)
bot_flag("joined", 300)
click("1 · worksession", 30, pane="left", loose=False)
time.sleep(5)
shot("session-open")
bot_flag("history", 1800)
shot("history-posted")
