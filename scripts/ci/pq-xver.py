#!/usr/bin/env python3

# Connects two simplex-chat CLIs through a local smp-server with a one-time invitation, exchanges messages both ways,
# and fails unless both contacts send and receive with post-quantum encryption. Runs once with each CLI as the inviter.
# Usage: pq-xver.py <released CLI> <branch CLI> <smp-server> <work dir>

import json
import os
import re
import socket
import subprocess
import sys
import time

from websockets.sync.client import connect

released, branch, server, work = sys.argv[1:5]


def log(*args):
    print(time.strftime("%H:%M:%S"), *args, flush=True)


def wait_port(port, proc, secs=60):
    deadline = time.time() + secs
    while time.time() < deadline:
        with socket.socket() as s:
            if s.connect_ex(("127.0.0.1", port)) == 0:
                return
        time.sleep(0.5)
    print(subprocess.run(["ss", "-ltnp"], capture_output=True, text=True).stdout, flush=True)
    sys.exit(f"error: nothing listens on port {port} after {secs} s; process exit code: {proc.poll()}")


def start_server():
    env = dict(os.environ, SMP_SERVER_CFG_PATH=f"{work}/smp/cfg", SMP_SERVER_LOG_PATH=f"{work}/smp/log")
    subprocess.run([server, "init", "--yes", "--no-password", "--ip", "127.0.0.1", "--source-code"], env=env, check=True)
    fingerprint = open(f"{work}/smp/cfg/fingerprint").read().strip()
    ini_path = f"{work}/smp/cfg/smp-server.ini"
    ini = open(ini_path).read()
    ini = re.sub(r"^port = .*$", "port = 5223", ini, flags=re.M)
    ini = re.sub(r"^https = ", "# https = ", ini, flags=re.M)
    open(ini_path, "w").write(ini)
    out = open(f"{work}/smp-server.log", "w")
    proc = subprocess.Popen([server, "start"], env=env, stdout=out, stderr=subprocess.STDOUT)
    wait_port(5223, proc)
    return proc, f"smp://{fingerprint}@127.0.0.1:5223"


class Chat:
    def __init__(self, label, cli, name, port, smp):
        self.label, self.name, self.corr, self.events = label, name, 0, []
        out = open(f"{work}/{label}.log", "w")
        args = [cli, "-d", f"{work}/{label}/db", "-s", smp, "--smp-proxy", "never", "--user-display-name", name, "-p", str(port)]
        self.proc = subprocess.Popen(args, stdout=out, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
        wait_port(port, self.proc)
        self.ws = connect(f"ws://127.0.0.1:{port}", max_size=None)

    def recv(self, secs):
        try:
            return json.loads(self.ws.recv(timeout=secs))
        except TimeoutError:
            return None

    def cmd(self, command, secs=60):
        self.corr += 1
        corr = str(self.corr)
        log(self.label, ">", command[:120])
        self.ws.send(json.dumps({"corrId": corr, "cmd": command}))
        deadline = time.time() + secs
        while time.time() < deadline:
            msg = self.recv(deadline - time.time())
            if msg is None:
                break
            if msg.get("corrId") == corr:
                resp = msg["resp"]
                log(self.label, "<", resp.get("type"))
                if resp.get("type") in ("chatCmdError", "chatError"):
                    sys.exit(f"error: {self.label} {command}: {json.dumps(resp)[:2000]}")
                return resp
            self.events.append(msg["resp"])
        sys.exit(f"error: {self.label} no response to {command} in {secs} s")

    def event(self, kind, match=lambda e: True, secs=60):
        deadline = time.time() + secs
        while True:
            for i, e in enumerate(self.events):
                if e.get("type") == kind and match(e):
                    return self.events.pop(i)
            left = deadline - time.time()
            if left <= 0:
                sys.exit(f"error: {self.label} no {kind} event in {secs} s")
            msg = self.recv(left)
            if msg is not None:
                self.events.append(msg["resp"])

    def stop(self):
        self.ws.close()
        self.proc.terminate()
        self.proc.wait(30)


def texts(event):
    return [ci.get("chatItem", {}).get("content", {}).get("msgContent", {}).get("text") for ci in event.get("chatItems", [])]


def scenario(label, inviter_cli, joiner_cli, smp):
    inviter = Chat(f"{label}-inviter", inviter_cli, "inviter", 5225, smp)
    joiner = Chat(f"{label}-joiner", joiner_cli, "joiner", 5226, smp)
    link = inviter.cmd("/_connect 1")["connLinkInvitation"]["connFullLink"]
    joiner.cmd(f"/_connect 1 {link}")
    contacts = {inviter: inviter.event("contactConnected", secs=120)["contact"], joiner: joiner.event("contactConnected", secs=120)["contact"]}
    log(label, "connected")
    peers = [(inviter, joiner), (joiner, inviter)]
    for n in range(1, 11):
        sender, receiver = peers[n % 2]
        text = f"{label} message {n}"
        sender.cmd(f"@{receiver.name} {text}")
        receiver.event("newChatItems", lambda e: text in texts(e))
        if n >= 4:
            enabled = []
            for chat in (inviter, joiner):
                conn = chat.cmd(f"/_info @{contacts[chat]['contactId']}")["contact"]["activeConn"]
                enabled.append((conn.get("pqSndEnabled"), conn.get("pqRcvEnabled")))
            log(label, "after", n, "messages: (pqSndEnabled, pqRcvEnabled) of inviter, joiner:", enabled)
            if enabled == [(True, True), (True, True)]:
                inviter.stop()
                joiner.stop()
                return n
    sys.exit(f"error: {label} post-quantum encryption is not enabled both ways after 10 messages")


os.makedirs(work, exist_ok=True)
srv, smp = start_server()
log("server", smp)
try:
    results = {
        "released invites, branch joins": scenario("released-branch", released, branch, smp),
        "branch invites, released joins": scenario("branch-released", branch, released, smp),
    }
finally:
    srv.terminate()
for name, n in results.items():
    log(f"{name}: both contacts send and receive with post-quantum encryption after {n} messages")
