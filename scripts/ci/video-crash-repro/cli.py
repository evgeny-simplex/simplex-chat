#!/usr/bin/env python3

# Drives the chat CLI through its WebSocket API (simplex-chat -p <port>).
# Usage: cli.py <port> connect <link>                         connect by the link, print the contact's id once connected
#        cli.py <port> send <contact id> <file> <image> <duration>
#                                                             send the file as a video message with the image (a data
#                                                             URI, from a file) and the duration, and wait for the upload

import json
import sys
import time

from websockets.sync.client import connect


def request(ws, cmd):
    print(f"> {cmd[:300]}", file=sys.stderr, flush=True)
    ws.send(json.dumps({"corrId": "1", "cmd": cmd}))
    return event(ws, lambda msg: msg.get("corrId") == "1", 60)


def event(ws, matches, secs):
    deadline = time.time() + secs
    while time.time() < deadline:
        msg = json.loads(ws.recv(timeout=max(deadline - time.time(), 0.1)))
        print(f"< {msg.get('corrId')} {msg['resp'].get('type')}", file=sys.stderr, flush=True)
        if matches(msg):
            return msg["resp"]
    raise TimeoutError(f"no expected response in {secs} s")


def main():
    port, command, args = sys.argv[1], sys.argv[2], sys.argv[3:]
    with connect(f"ws://127.0.0.1:{port}", max_size=None, open_timeout=30) as ws:
        if command == "connect":
            resp = request(ws, f"/c {args[0]}")
            if resp["type"] not in ("sentConfirmation", "sentInvitation"):
                sys.exit(f"connect: {json.dumps(resp)[:2000]}")
            resp = event(ws, lambda msg: msg["resp"].get("type") == "contactConnected", 180)
            print(resp["contact"]["contactId"])
        elif command == "send":
            contact, path, image, duration = args[0], args[1], open(args[2]).read().strip(), int(args[3])
            content = {"type": "video", "text": "", "image": image, "duration": duration}
            resp = request(ws, f"/_send @{contact} json " + json.dumps([{"fileSource": {"filePath": path}, "msgContent": content, "mentions": {}}]))
            if resp["type"] != "newChatItems":
                sys.exit(f"send: {json.dumps(resp)[:2000]}")
            resp = event(ws, lambda msg: msg["resp"].get("type") in ("sndFileCompleteXFTP", "sndFileError"), 300)
            if resp["type"] != "sndFileCompleteXFTP":
                sys.exit(f"upload: {json.dumps(resp)[:2000]}")
            print("uploaded", file=sys.stderr, flush=True)
        else:
            sys.exit(f"unknown command: {command}")


main()
