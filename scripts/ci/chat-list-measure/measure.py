#!/usr/bin/env python3
"""Times `/_get chats 1 pcc=on` of libsimplex builds on one chat database and compares their responses.

Each measured call runs in a new process: the library is loaded, the Haskell runtime started with the
desktop app's options (simplex-api.c), the database opened by chat_migrate_init, and the command sent by
chat_send_cmd_retry, as the desktop app sends it at start, before the chat is started.

Usage:
  measure.py run <data dir> <out dir> <passes> <name>=<libs dir> <name>=<libs dir>
  measure.py open <libs dir> <db prefix>
  measure.py call <libs dir> <db prefix> <out json> <calls> [<response file>]
"""

import ctypes
import hashlib
import json
import os
import sqlite3
import statistics
import subprocess
import sys
import time

CMD = b"/_get chats 1 pcc=on"
RTS = [b"simplex", b"+RTS", b"-A4m", b"-kc4k", b"-xn"]
_keep = []


def load(libs):
    lib = ctypes.CDLL(os.path.join(libs, "libsimplex.so"))
    argc = ctypes.c_int(len(RTS))
    argv = (ctypes.c_char_p * (len(RTS) + 1))(*RTS, None)
    pargv = ctypes.cast(argv, ctypes.POINTER(ctypes.c_char_p))
    _keep.extend([argc, argv, pargv])
    lib.hs_init_with_rtsopts.argtypes = [ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.POINTER(ctypes.c_char_p))]
    lib.hs_init_with_rtsopts.restype = None
    lib.hs_init_with_rtsopts(ctypes.byref(argc), ctypes.byref(pargv))
    lib.chat_migrate_init.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.POINTER(ctypes.c_void_p)]
    lib.chat_migrate_init.restype = ctypes.c_void_p
    lib.chat_send_cmd_retry.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    lib.chat_send_cmd_retry.restype = ctypes.c_void_p
    return lib


LIBC = ctypes.CDLL(None)
LIBC.free.argtypes = [ctypes.c_void_p]


def take(ptr):
    s = ctypes.string_at(ptr)
    LIBC.free(ptr)
    return s


def open_ctrl(lib, prefix):
    ctrl = ctypes.c_void_p()
    r = take(lib.chat_migrate_init(prefix.encode(), b"", b"yesUp", ctypes.byref(ctrl)))
    if json.loads(r).get("type") != "ok":
        sys.exit("chat_migrate_init: " + r.decode())
    return ctrl


def send(lib, ctrl, cmd):
    t0 = time.perf_counter()
    ptr = lib.chat_send_cmd_retry(ctrl, cmd, 0)
    t1 = time.perf_counter()
    return t1 - t0, take(ptr)


def query_counts(lib, ctrl):
    _, r = send(lib, ctrl, b"/sql slow")
    res = json.loads(r)["result"]
    return {q["query"]: q["queryStats"]["count"] for q in res["chatQueries"]}


def call(libs, prefix, out, calls, resp_file=None):
    lib = load(libs)
    t0 = time.perf_counter()
    ctrl = open_ctrl(lib, prefix)
    open_s = time.perf_counter() - t0
    track = os.environ.get("SIMPLEX_TRACK_QUERIES") == "all"
    before = query_counts(lib, ctrl) if track else None
    times, digests, statements = [], [], None
    for i in range(calls):
        t, r = send(lib, ctrl, CMD)
        times.append(t)
        digests.append(hashlib.sha256(r).hexdigest())
        if i == 0:
            res = json.loads(r)["result"]
            if res.get("type") != "apiChats":
                sys.exit("unexpected response: " + r[:2000].decode(errors="replace"))
            chats, size = len(res["chats"]), len(r)
            if resp_file:
                with open(resp_file, "wb") as f:
                    f.write(r)
            if track:
                after = query_counts(lib, ctrl)
                statements = {q: n - before.get(q, 0) for q, n in after.items() if n != before.get(q, 0)}
    with open(out, "w") as f:
        json.dump({"open_s": open_s, "times_s": times, "digests": digests, "chats": chats, "bytes": size, "statements": statements}, f)


def child(args, env=None):
    subprocess.run([sys.executable, os.path.abspath(__file__)] + args, check=True, env=env)


def drop_caches():
    subprocess.run(["sudo", "sh", "-c", "sync; echo 3 > /proc/sys/vm/drop_caches"], check=True)


def run(data, out, passes, builds):
    os.makedirs(out, exist_ok=True)
    prefix = os.path.join(data, "simplex_v1")
    child(["open", builds[0][1], prefix])
    db = sqlite3.connect(prefix + "_agent.db")
    db.execute("INSERT OR IGNORE INTO users (user_id) VALUES (1)")
    db.commit()
    db.close()

    def measure(name, libs, mode, n, calls, resp=None, env=None):
        path = os.path.join(out, "%s-%s-%d.json" % (name, mode, n))
        child(["call", libs, prefix, path, str(calls)] + ([resp] if resp else []), env)
        with open(path) as f:
            r = json.load(f)
        r.update({"build": name, "mode": mode, "pass": n})
        return r

    results = []
    for name, libs in builds:
        env = dict(os.environ, SIMPLEX_TRACK_QUERIES="all")
        results.append(measure(name, libs, "statements", 0, 1, os.path.join(out, "response-%s.json" % name), env))
    for n in range(1, passes + 1):
        order = builds if n % 2 else builds[::-1]
        for name, libs in order:
            drop_caches()
            results.append(measure(name, libs, "cold", n, 1))
        for name, libs in order:
            results.append(measure(name, libs, "warm", n, 5))
    with open(os.path.join(out, "results.json"), "w") as f:
        json.dump(results, f, indent=1)
    report(results, builds, out)


def ms(xs):
    return "%.0f" % (1000 * statistics.median(xs)) if xs else "-"


def report(results, builds, out):
    names = [b[0] for b in builds]
    digests = sorted({d for r in results for d in r["digests"]})
    lines = ["## /_get chats 1 pcc=on, %d chats" % results[0]["chats"], ""]
    lines.append("Responses: %d distinct of %d, %s bytes" % (len(digests), sum(len(r["digests"]) for r in results), results[0]["bytes"]))
    for name in names:
        lines.append("- %s: %s" % (name, ", ".join(sorted({d[:16] for r in results if r["build"] == name for d in r["digests"]}))))
    lines += ["", "| build | statements | cold, first call, ms | warm, first call, ms | warm, calls 2-5, ms | open, ms |", "|---|---|---|---|---|---|"]
    for name in names:
        rs = [r for r in results if r["build"] == name]
        st = [r for r in rs if r["mode"] == "statements"][0]["statements"]
        cold = [r["times_s"][0] for r in rs if r["mode"] == "cold"]
        warm1 = [r["times_s"][0] for r in rs if r["mode"] == "warm"]
        warm = [t for r in rs if r["mode"] == "warm" for t in r["times_s"][1:]]
        opens = [r["open_s"] for r in rs if r["mode"] == "warm"]
        lines.append("| %s | %d | %s | %s | %s | %s |" % (name, sum(st.values()), ms(cold), ms(warm1), ms(warm), ms(opens)))
    lines += ["", "Passes: medians of %d cold and %d warm processes per build, interleaved." % (len(cold), len(warm1)), ""]
    for name in names:
        st = [r for r in results if r["build"] == name and r["mode"] == "statements"][0]["statements"]
        lines += ["### Statements of %s" % name, "", "| count | query |", "|---|---|"]
        for q, c in sorted(st.items(), key=lambda x: -x[1]):
            lines.append("| %d | `%s` |" % (c, " ".join(q.split())[:160]))
        lines.append("")
    text = "\n".join(lines)
    print(text)
    with open(os.path.join(out, "report.md"), "w") as f:
        f.write(text)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write(text + "\n")
    if len(digests) != 1:
        sys.exit("responses differ")


def main():
    cmd = sys.argv[1]
    if cmd == "open":
        lib = load(sys.argv[2])
        open_ctrl(lib, sys.argv[3])
        os._exit(0)
    elif cmd == "call":
        call(sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5]), sys.argv[6] if len(sys.argv) > 6 else None)
        os._exit(0)
    elif cmd == "run":
        builds = [tuple(a.split("=", 1)) for a in sys.argv[5:]]
        run(sys.argv[2], sys.argv[3], int(sys.argv[4]), builds)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
