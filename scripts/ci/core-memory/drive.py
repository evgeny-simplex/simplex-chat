import asyncio
import json
import os
import re
import shutil
import signal
import sys
import time
from pathlib import Path

import websockets

sys.path.insert(0, str(Path(__file__).resolve().parent))
import eventlog

CLI = os.environ["CLI"]
SERVER = os.environ["SMP_SERVER"]
KEY = "core-memory-key"
HEAP_START = 0x4200000000
HEAP_END = HEAP_START + (1 << 40)
TICKS = os.sysconf("SC_CLK_TCK")
REST_S = int(os.environ.get("REST_S", "60"))
AFTER_S = int(os.environ.get("AFTER_S", "45"))
R1_MESSAGES = int(os.environ.get("R1_MESSAGES", "500"))


def log(*args):
    print(time.strftime("%H:%M:%S"), *args, flush=True)


class Side:
    def __init__(self):
        self.names = []
        self.invited = []


class Chat:
    def __init__(self, name, home, port, out, side, rts=(), log_files=False):
        self.name = name
        self.home = Path(home)
        self.port = port
        self.out = Path(out)
        self.side = side
        self.rts = list(rts)
        self.log_files = log_files
        self.proc = None
        self.ws = None
        self.reader = None
        self.pending = {}
        self.seq = 0
        self.counts = {}
        self.items = 0

    def args(self):
        rts = list(self.rts)
        if self.log_files:
            rts += [f"-S{self.out}/gc.txt", "-l-ag", f"-ol{self.out}/rts.eventlog", "--eventlog-flush-interval=1"]
        a = [CLI, "-d", str(self.home / "simplex_v1"), "-p", str(self.port), "--user-display-name", self.name,
             "-s", SERVER, "-y", "-q", "4096", "-k", KEY, "--disable-backup"]
        return a + (["+RTS", *rts, "-RTS"] if rts else [])

    async def start(self):
        self.out.mkdir(parents=True, exist_ok=True)
        self.home.mkdir(parents=True, exist_ok=True)
        args = self.args()
        with open(self.out / "cmd.txt", "a") as f:
            f.write(" ".join(args) + "\n")
        self.stdout = open(self.out / "stdout.txt", "ab")
        self.proc = await asyncio.create_subprocess_exec(*args, stdin=asyncio.subprocess.DEVNULL, stdout=self.stdout, stderr=asyncio.subprocess.STDOUT, cwd=str(self.out))
        self.started = time.time()
        deadline = time.time() + 90
        while True:
            if self.proc.returncode is not None:
                raise RuntimeError(f"{self.name} exited with {self.proc.returncode}")
            try:
                self.ws = await websockets.connect(f"ws://127.0.0.1:{self.port}", max_size=None, ping_interval=None)
                break
            except (OSError, websockets.exceptions.WebSocketException):
                if time.time() > deadline:
                    raise
                await asyncio.sleep(0.2)
        self.reader = asyncio.create_task(self.read())
        log(f"{self.name} started, pid {self.proc.pid}")

    async def read(self):
        async for msg in self.ws:
            d = json.loads(msg)
            resp = d.get("resp", {})
            kind = resp.get("type", "?")
            corr = d.get("corrId")
            if corr is not None and corr in self.pending:
                self.pending.pop(corr).set_result(resp)
                continue
            self.counts[kind] = self.counts.get(kind, 0) + 1
            if kind == "newChatItems":
                self.items += len(resp.get("chatItems", []))
            elif kind == "contactConnected":
                self.side.names.append(resp["contact"]["localDisplayName"])
            elif kind == "receivedGroupInvitation":
                self.side.invited.append(resp["groupInfo"]["groupId"])

    async def cmd(self, s, timeout=120):
        self.seq += 1
        corr = str(self.seq)
        fut = asyncio.get_running_loop().create_future()
        self.pending[corr] = fut
        await self.ws.send(json.dumps({"corrId": corr, "cmd": s}))
        resp = await asyncio.wait_for(fut, timeout)
        if resp.get("type") in ("chatCmdError", "chatError"):
            raise RuntimeError(f"{self.name} {s[:60]}: {json.dumps(resp)[:500]}")
        return resp

    async def stop(self):
        if self.proc is None or self.proc.returncode is not None:
            return
        self.proc.send_signal(signal.SIGINT)
        try:
            await asyncio.wait_for(self.proc.wait(), 60)
        except asyncio.TimeoutError:
            self.proc.kill()
            await self.proc.wait()
        if self.reader:
            self.reader.cancel()
        self.stdout.close()
        log(f"{self.name} stopped: {self.proc.returncode}")


async def wait_until(cond, timeout, what):
    deadline = time.time() + timeout
    while not cond():
        if time.time() > deadline:
            raise RuntimeError(f"timeout: {what}")
        await asyncio.sleep(0.1)


async def add_contacts(a, b, target, batch=25):
    while len(a.side.names) < target:
        have = len(a.side.names)
        k = min(batch, target - have)
        links = []
        for _ in range(k):
            r = await a.cmd("/c")
            links.append(r["connLinkInvitation"]["connFullLink"])
        for link in links:
            await b.cmd(f"/c {link}")
        await wait_until(lambda: len(a.side.names) >= have + k and len(b.side.names) >= have + k, 300, f"{have + k} contacts")
        log(f"contacts: {len(a.side.names)}")


async def add_groups(a, b, target):
    start = len(a.side.invited)
    n = target - start
    joined = b.counts.get("joinedGroupMember", 0)
    peer = b.side.names[0]
    for i in range(n):
        g = f"g{start + i + 1}"
        await b.cmd(f"/g {g}")
        await b.cmd(f"/a {g} {peer}")
    await wait_until(lambda: len(a.side.invited) >= target, 300, "group invitations")
    for gid in a.side.invited[start:target]:
        await a.cmd(f"/_join #{gid}")
    await wait_until(lambda: b.counts.get("joinedGroupMember", 0) >= joined + n, 300, "group members joined")
    log(f"groups: {len(a.side.invited)}")


def smaps(pid):
    vmas = []
    cur = None
    with open(f"/proc/{pid}/smaps") as f:
        for line in f:
            m = re.match(r"^([0-9a-f]+)-([0-9a-f]+) (\S+) \S+ \S+ \S+\s*(.*)$", line)
            if m:
                cur = {"start": int(m.group(1), 16), "end": int(m.group(2), 16), "perms": m.group(3), "path": m.group(4).strip()}
                vmas.append(cur)
                continue
            m = re.match(r"^(\w+):\s+(\d+) kB$", line)
            if m and cur is not None:
                cur[m.group(1)] = int(m.group(2)) * 1024
    return vmas


def classify(v):
    path, perms = v["path"], v["perms"]
    if path == os.path.realpath(CLI):
        return "binary code" if "x" in perms else "binary data"
    if path == "[heap]":
        return "malloc heap"
    if path.startswith("[stack"):
        return "main stack"
    if path.startswith("["):
        return "kernel"
    if path:
        return "shared libraries code" if "x" in perms else "shared libraries data"
    if HEAP_START <= v["start"] < HEAP_END:
        return "rts heap"
    return "other anonymous"


def memory(pid):
    out = {}
    for v in smaps(pid):
        c = classify(v)
        o = out.setdefault(c, {"rss": 0, "private_dirty": 0, "anonymous": 0, "virtual": 0, "vmas": 0})
        o["rss"] += v.get("Rss", 0)
        o["private_dirty"] += v.get("Private_Dirty", 0)
        o["anonymous"] += v.get("Anonymous", 0)
        o["virtual"] += v["end"] - v["start"]
        o["vmas"] += 1
    status = {}
    with open(f"/proc/{pid}/status") as f:
        for line in f:
            k, _, val = line.partition(":")
            if k in ("VmRSS", "VmHWM", "RssAnon", "RssFile", "Threads"):
                status[k] = int(val.split()[0]) * (1024 if "kB" in val else 1)
    with open(f"/proc/{pid}/stat") as f:
        fields = f.read().rsplit(")", 1)[1].split()
    cpu = (int(fields[11]) + int(fields[12])) / TICKS
    return {"classes": out, "status": status, "cpu_s": cpu}


def gc_lines(path):
    rows = []
    if not path.exists():
        return rows
    for line in path.read_text(errors="replace").splitlines():
        m = re.match(r"^\s*(\d+)\s+(\d+)\s+(\d+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+\d+\s+\d+\s+\(Gen:\s*(\d+)\)", line)
        if m:
            rows.append({"alloc": int(m.group(1)), "copied": int(m.group(2)), "live": int(m.group(3)), "gc_cpu": float(m.group(4)), "gc_elapsed": float(m.group(5)), "cpu": float(m.group(6)), "elapsed": float(m.group(7)), "gen": int(m.group(8))})
    return rows


def gc_summary(path):
    text = path.read_text(errors="replace") if path.exists() else ""
    out = {}
    for key, pat in {
        "allocated": r"([\d,]+) bytes allocated in the heap",
        "copied": r"([\d,]+) bytes copied during GC",
        "max_residency": r"([\d,]+) bytes maximum residency",
        "max_slop": r"([\d,]+) bytes maximum slop",
        "total_memory_mib": r"(\d+) MiB total memory in use",
        "fragmentation_mib": r"\((\d+) MiB lost due to fragmentation\)",
        "gen0_colls": r"Gen\s+0\s+(\d+) colls",
        "gen1_colls": r"Gen\s+1\s+(\d+) colls",
        "mut_cpu": r"MUT\s+time\s+([\d.]+)s",
        "gc_cpu": r"GC\s+time\s+([\d.]+)s",
        "total_cpu": r"Total\s+time\s+([\d.]+)s",
    }.items():
        m = re.search(pat, text)
        if m:
            out[key] = float(m.group(1).replace(",", ""))
    return out


def rts_state(out):
    rows = gc_lines(out / "gc.txt")
    state = {"gcs": len(rows), "major_gcs": sum(r["gen"] > 0 for r in rows), "allocated": sum(r["alloc"] for r in rows), "copied": sum(r["copied"] for r in rows)}
    majors = [r for r in rows if r["gen"] > 0]
    if majors:
        state["last_major_live"] = majors[-1]["live"]
    if rows:
        state["gc_cpu"] = round(sum(r["gc_cpu"] for r in rows), 3)
        state["max_live"] = max(r["live"] for r in rows)
    ev = out / "rts.eventlog"
    if ev.exists():
        try:
            gcs = eventlog.gcs(eventlog.parse(ev))
        except Exception as e:
            gcs = []
            state["eventlog_error"] = repr(e)
        sized = [g for g in gcs if "heap" in g]
        if sized:
            g = sized[-1]
            state.update(heap=g.get("heap"), blocks=g.get("blocks"), live=g.get("live"), frag=g.get("frag"), max_heap=max(x["heap"] for x in sized))
        mj = [g for g in gcs if "got" in g]
        if mj:
            g = mj[-1]
            state.update(major_heap=g.get("heap"), major_blocks=g.get("blocks"), major_live=g.get("live"), got=g["got"], need=g["need"], returned=g["returned"])
    return state


def sample(chat, mark):
    m = memory(chat.proc.pid)
    m["mark"] = mark
    m["t"] = round(time.time() - chat.started, 2)
    if chat.log_files:
        m["rts"] = rts_state(chat.out)
    m["events"] = dict(chat.counts)
    m["items"] = chat.items
    return m


def reset_peak(pid):
    try:
        Path(f"/proc/{pid}/clear_refs").write_text("5")
        return True
    except OSError:
        return False


async def watch_peak(chat, stop, series):
    peak = 0
    t0 = time.time()
    while not stop.is_set():
        try:
            with open(f"/proc/{chat.proc.pid}/status") as f:
                for line in f:
                    if line.startswith("VmRSS:"):
                        rss = int(line.split()[1]) * 1024
                        peak = max(peak, rss)
                        series.append((round(time.time() - t0, 2), rss))
        except OSError:
            break
        await asyncio.sleep(0.1)
    return peak


async def receive(a, b, label, sends, expect):
    reset = reset_peak(a.proc.pid)
    stop = asyncio.Event()
    series = []
    watcher = asyncio.create_task(watch_peak(a, stop, series))
    before = sample(a, f"{label} start")
    t0 = time.time()
    n0 = a.items
    for contact, text in sends:
        await b.cmd(f"@{contact} {text}")
    sent = time.time() - t0
    await wait_until(lambda: a.items - n0 >= expect, 900, f"{label}: {expect} items")
    took = time.time() - t0
    stop.set()
    peak = await watcher
    after = sample(a, f"{label} end")
    r = {"before": before, "after": after, "sent_s": round(sent, 2), "received_s": round(took, 2), "messages": expect,
         "peak_rss_sampled": peak, "vmhwm_reset": reset, "cpu_s": round(after["cpu_s"] - before["cpu_s"], 2), "rss_series": series[::5]}
    log(f"{label}: {expect} items in {took:.1f} s, peak RSS {peak / 2**20:.1f} MiB, CPU {r['cpu_s']} s")
    return r


async def measure_run(snap, run_dir, run):
    names = json.loads((snap / "names.json").read_text())
    work = run_dir / "work"
    if work.exists():
        shutil.rmtree(work)
    shutil.copytree(snap / "dbs", work)
    profile = run.get("profile", False)
    rts = list(run["rts"]) + ["--disable-delayed-os-memory-return"]
    if profile:
        rts += ["-hT", "-i10"]
    bside, aside = Side(), Side()
    bside.names = list(names["bob_names"])
    b = Chat("bob", work / "b", 5226, run_dir / "b", bside)
    a = Chat("alice", work / "a", 5225, run_dir / "a", aside, rts, log_files=not profile)
    result = {"name": run["name"], "checkpoint": run["checkpoint"], "rts": run["rts"], "profile": profile,
              "contacts": names["contacts"], "groups": names["groups"], "samples": []}
    await b.start()
    await a.start()
    try:
        for c in run.get("commands", []):
            result.setdefault("command_results", []).append(await a.cmd(c))
        await asyncio.sleep(10)
        result["samples"].append(sample(a, "started"))
        await asyncio.sleep(max(0, REST_S - 10))
        result["samples"].append(sample(a, "rest"))
        if names["contacts"] > 0:
            sends = [(bside.names[0], f"r1 {i}") for i in range(R1_MESSAGES)]
            result["r1"] = await receive(a, b, "r1", sends, R1_MESSAGES)
            await asyncio.sleep(AFTER_S)
            result["samples"].append(sample(a, "after r1"))
            if names["contacts"] > 1:
                sends = [(n, "r2") for n in bside.names]
                result["r2"] = await receive(a, b, "r2", sends, len(sends))
                await asyncio.sleep(AFTER_S)
                result["samples"].append(sample(a, "after r2"))
    finally:
        await a.stop()
        await b.stop()
    result["gc_summary"] = gc_summary(run_dir / "a" / "gc.txt")
    if profile:
        result["heap_profile"] = heap_profile(run_dir / "a" / "simplex-chat.hp")
    (run_dir / "result.json").write_text(json.dumps(result, indent=1))
    shutil.rmtree(work)
    return result


def heap_profile(path):
    if not path.exists():
        return None
    samples = []
    cur = None
    for line in path.read_text(errors="replace").splitlines():
        if line.startswith("BEGIN_SAMPLE"):
            cur = {"t": float(line.split()[1]), "types": {}}
        elif line.startswith("END_SAMPLE"):
            if cur is not None:
                samples.append(cur)
            cur = None
        elif cur is not None and "\t" in line:
            name, _, val = line.rpartition("\t")
            cur["types"][name] = cur["types"].get(name, 0) + int(val)
    return samples


async def setup(base, checkpoints):
    aside, bside = Side(), Side()
    live = base / "live"
    made = {}

    def chats():
        return (Chat("alice", live / "a", 5225, base / "setup" / "a", aside),
                Chat("bob", live / "b", 5226, base / "setup" / "b", bside))

    a, b = chats()
    await b.start()
    await a.start()
    await asyncio.sleep(3)
    for i, (name, contacts, groups) in enumerate(checkpoints):
        await add_contacts(a, b, contacts)
        if groups > len(aside.invited):
            await add_groups(a, b, groups)
        await asyncio.sleep(5)
        await a.stop()
        await b.stop()
        snap = base / "snapshots" / name
        if snap.exists():
            shutil.rmtree(snap)
        shutil.copytree(live, snap / "dbs")
        made[name] = {"contacts": len(aside.names), "groups": len(aside.invited), "bob_names": list(bside.names)}
        (snap / "names.json").write_text(json.dumps(made[name]))
        log(f"snapshot {name}: {made[name]['contacts']} contacts, {made[name]['groups']} groups")
        if i + 1 < len(checkpoints):
            a, b = chats()
            await b.start()
            await a.start()
            await asyncio.sleep(3)
    return made


async def main():
    global REST_S, AFTER_S, R1_MESSAGES
    base = Path(sys.argv[1])
    plan = json.loads(Path(sys.argv[2]).read_text())
    REST_S = plan.get("rest_s", REST_S)
    AFTER_S = plan.get("after_s", AFTER_S)
    R1_MESSAGES = plan.get("r1_messages", R1_MESSAGES)
    made = await setup(base, plan["checkpoints"])
    results = []
    for run in plan["runs"]:
        snap = base / "snapshots" / run["checkpoint"]
        run_dir = base / "runs" / run["name"]
        run_dir.mkdir(parents=True, exist_ok=True)
        log(f"run {run['name']}: {run['checkpoint']} {' '.join(run['rts'])}")
        try:
            results.append(await measure_run(snap, run_dir, run))
        except Exception as e:
            log(f"run {run['name']} failed: {e!r}")
            results.append({"name": run["name"], "checkpoint": run["checkpoint"], "rts": run["rts"], "error": repr(e)})
        (base / "results.json").write_text(json.dumps({"checkpoints": made, "results": results}, indent=1))


asyncio.run(main())
