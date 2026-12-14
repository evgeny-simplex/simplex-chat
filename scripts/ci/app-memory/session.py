import asyncio
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import time
from pathlib import Path

import websockets

CLI = os.environ["CLI"]
SMP_SERVER_BIN = os.environ["SMP_SERVER_BIN"]
CONTACTS = int(os.environ.get("CONTACTS", "300"))
MESSAGES = int(os.environ.get("MESSAGES", "500"))
REST_S = int(os.environ.get("REST_S", "60"))
AFTER_S = int(os.environ.get("AFTER_S", "45"))
GHC_HEAP_START = 0x4200000000
GHC_HEAP_END = GHC_HEAP_START + (1 << 40)
SMAPS_FIELDS = ("Rss", "Pss", "Private_Dirty", "Anonymous", "LazyFree", "Swap")


def log(*args):
    print(time.strftime("%H:%M:%S"), *args, flush=True)


def run(*args, **kw):
    kw.setdefault("check", True)
    kw.setdefault("capture_output", True)
    kw.setdefault("text", True)
    return subprocess.run([str(a) for a in args], **kw)


def wait_port(port, proc, secs):
    deadline = time.time() + secs
    while True:
        try:
            socket.create_connection(("127.0.0.1", port), 1).close()
            return
        except OSError:
            if proc.poll() is not None or time.time() > deadline:
                raise RuntimeError(f"nothing listens on {port}")
            time.sleep(0.2)


def start_server(work):
    base = work / "smp"
    env = {**os.environ, "SMP_SERVER_CFG_PATH": str(base / "etc"), "SMP_SERVER_LOG_PATH": str(base / "var")}
    (base / "etc").mkdir(parents=True, exist_ok=True)
    (base / "var").mkdir(parents=True, exist_ok=True)
    run(SMP_SERVER_BIN, "init", "--yes", "--ip", "127.0.0.1", "--no-password", "--disable-web", env=env)
    ini = base / "etc" / "smp-server.ini"
    ini.write_text(re.sub(r"^port = .*$", "port = 5223", ini.read_text(), flags=re.M))
    proc = subprocess.Popen([SMP_SERVER_BIN, "start"], env=env, stdin=subprocess.DEVNULL, stdout=open(base / "server.log", "ab"), stderr=subprocess.STDOUT)
    wait_port(5223, proc, 60)
    fingerprint = (base / "etc" / "fingerprint").read_text().strip()
    return proc, f"smp://{fingerprint}@127.0.0.1:5223"


class Chat:
    def __init__(self, name, home, port, out, server):
        self.name = name
        self.home = Path(home)
        self.port = port
        self.out = Path(out)
        self.server = server
        self.proc = None
        self.ws = None
        self.reader = None
        self.pending = {}
        self.seq = 0
        self.names = []
        self.rcvd = 0
        self.statuses = {}

    async def start(self):
        self.out.mkdir(parents=True, exist_ok=True)
        self.home.mkdir(parents=True, exist_ok=True)
        args = [CLI, "-d", str(self.home / "simplex_v1"), "-p", str(self.port), "--user-display-name", self.name, "-s", self.server, "-y", "-q", "4096"]
        self.stdout = open(self.out / f"{self.name}.log", "ab")
        self.proc = await asyncio.create_subprocess_exec(*args, stdin=asyncio.subprocess.DEVNULL, stdout=self.stdout, stderr=asyncio.subprocess.STDOUT)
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
            corr = d.get("corrId")
            if corr is not None and corr in self.pending:
                self.pending.pop(corr).set_result(resp)
                continue
            kind = resp.get("type")
            if kind == "contactConnected":
                self.names.append(resp["contact"]["localDisplayName"])
            elif kind == "chatItemsStatusesUpdated":
                for item in resp.get("chatItems", []):
                    status = item.get("chatItem", {}).get("meta", {}).get("itemStatus", {}).get("type", "?")
                    self.statuses[status] = self.statuses.get(status, 0) + 1
                    if status == "sndRcvd":
                        self.rcvd += 1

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
    while len(a.names) < target:
        have = len(a.names)
        k = min(batch, target - have)
        links = []
        for _ in range(k):
            r = await a.cmd("/c")
            links.append(r["connLinkInvitation"]["connFullLink"])
        for link in links:
            await b.cmd(f"/c {link}")
        await wait_until(lambda: len(a.names) >= have + k and len(b.names) >= have + k, 300, f"{have + k} contacts")
        log(f"contacts: {len(a.names)}")


async def make_checkpoint(work, server):
    live = work / "live"
    a = Chat("alice", live / "alice", 5225, work / "setup", server)
    b = Chat("bob", live / "bob", 5226, work / "setup", server)
    await b.start()
    await a.start()
    await asyncio.sleep(3)
    started = time.time()
    await add_contacts(a, b, CONTACTS)
    log(f"{CONTACTS} contacts in {time.time() - started:.0f} s")
    await asyncio.sleep(5)
    await a.stop()
    await b.stop()
    checkpoint = work / "checkpoint"
    shutil.copytree(live, checkpoint)
    (checkpoint / "names.json").write_text(json.dumps(b.names))
    return b.names


def classify_linux(vma):
    path = vma["path"]
    if path.endswith("/libsimplex.so"):
        return "core code" if "x" in vma["perms"] else "core data"
    if "/libHS" in path:
        return "haskell libraries"
    if not path and GHC_HEAP_START <= vma["start"] < GHC_HEAP_END:
        return "ghc heap"
    if path == "[heap]":
        return "malloc heap"
    if not path:
        return "unnamed anonymous rw" if "w" in vma["perms"] else "unnamed anonymous ro/x"
    if path.startswith("[anon:dalvik-"):
        return "dalvik"
    if path.startswith(("[anon:scudo:", "[anon:libc_malloc")):
        return "malloc heap"
    if path.startswith(("[anon:stack_and_tls", "[stack")):
        return "stacks"
    if path.startswith("[anon:"):
        return "other named anonymous"
    if path.startswith("["):
        return "kernel"
    if path.endswith((".apk", ".oat", ".odex", ".vdex", ".art", ".jar", ".dex")):
        return "dex, oat and apk"
    if path.startswith("/dev/"):
        return "devices"
    if re.search(r"\.so(\.[0-9.]+)?$", path):
        return "native libraries"
    return "other files"


def parse_smaps(text):
    vmas = []
    cur = None
    for line in text.splitlines():
        m = re.match(r"^([0-9a-f]+)-([0-9a-f]+) (\S+) \S+ \S+ \S+\s*(.*)$", line)
        if m:
            cur = {"start": int(m.group(1), 16), "end": int(m.group(2), 16), "perms": m.group(3), "path": m.group(4).strip()}
            vmas.append(cur)
            continue
        m = re.match(r"^(\w+):\s+(\d+) kB$", line)
        if m and cur is not None:
            cur[m.group(1)] = int(m.group(2)) * 1024
    classes = {}
    for v in vmas:
        c = classify_linux(v)
        o = classes.setdefault(c, {f: 0 for f in SMAPS_FIELDS} | {"vmas": 0})
        for f in SMAPS_FIELDS:
            o[f] += v.get(f, 0)
        o["vmas"] += 1
    anon = sorted((v for v in vmas if not v["path"]), key=lambda v: v.get("Rss", 0), reverse=True)[:8]
    largest = [{"start": hex(v["start"]), "size": v["end"] - v["start"], "rss": v.get("Rss", 0), "perms": v["perms"]} for v in anon]
    return {"classes": classes, "largest_unnamed": largest}


def parse_status(text):
    out = {}
    for line in text.splitlines():
        k, _, val = line.partition(":")
        if k in ("VmRSS", "VmHWM", "RssAnon", "RssFile", "RssShmem", "VmSwap", "Threads"):
            n = int(val.split()[0])
            out[k] = n * 1024 if "kB" in val else n
    return out


def parse_stat_cpu(text, ticks):
    fields = text.rsplit(")", 1)[1].split()
    return (int(fields[11]) + int(fields[12])) / ticks


class Desktop:
    def __init__(self, out):
        self.display = ":99"
        self.xvfb = subprocess.Popen(["Xvfb", self.display, "-screen", "0", "1440x900x24", "-nolisten", "tcp"], stdin=subprocess.DEVNULL, stdout=open(out / "xvfb.log", "ab"), stderr=subprocess.STDOUT, start_new_session=True)
        time.sleep(2)
        self.wm = subprocess.Popen(["openbox", "--sm-disable"], env={**os.environ, "DISPLAY": self.display}, stdin=subprocess.DEVNULL, stdout=open(out / "openbox.log", "ab"), stderr=subprocess.STDOUT, start_new_session=True)
        self.proc = None

    def install(self, app, alice, out):
        self.app = Path(app)
        self.state = alice.parent / "desktop-state"
        data = self.state / "data" / "simplex"
        data.mkdir(parents=True)
        for f in alice.glob("simplex_v1_*"):
            if f.is_file():
                shutil.copy2(f, data / f.name)
        config = self.state / "config" / "simplex"
        config.mkdir(parents=True)
        (config / "settings.properties").write_text("NetworkSMPProxyMode=Never\nPrivacyDeliveryReceiptsSet=true\nAppUpdateNoticeShown=true\n")
        (self.state / "tmp").mkdir()

    def start(self, out):
        env = {**os.environ,
               "DISPLAY": self.display,
               "XDG_DATA_HOME": str(self.state / "data"),
               "XDG_CONFIG_HOME": str(self.state / "config"),
               "JAVA_TOOL_OPTIONS": f"-Djava.io.tmpdir={self.state / 'tmp'} -Dskiko.renderApi=SOFTWARE",
               "LD_LIBRARY_PATH": str(self.app / "lib" / "app" / "resources"),
               "GHCRTS": f"-S{out / 'ghc-gc.txt'}"}
        self.proc = subprocess.Popen([str(self.app / "bin" / "simplex")], env=env, stdin=subprocess.DEVNULL, stdout=open(out / "app.log", "ab"), stderr=subprocess.STDOUT, start_new_session=True)
        self.pid = self.proc.pid
        return self.pid

    def alive(self):
        return self.proc is not None and self.proc.poll() is None

    def status(self):
        return parse_status(Path(f"/proc/{self.pid}/status").read_text())

    def rss(self):
        return self.status().get("VmRSS", 0)

    def cpu(self):
        return parse_stat_cpu(Path(f"/proc/{self.pid}/stat").read_text(), os.sysconf("SC_CLK_TCK"))

    def reset_peak(self):
        Path(f"/proc/{self.pid}/clear_refs").write_text("5")

    def sample(self, out, mark):
        text = Path(f"/proc/{self.pid}/smaps").read_text()
        (out / f"smaps-{mark}.txt").write_text(text)
        return parse_smaps(text)

    def shot(self, out, name):
        run("import", "-window", "root", out / f"{name}.png", env={**os.environ, "DISPLAY": self.display}, check=False)

    def gc_lines(self, out):
        p = out / "ghc-gc.txt"
        return p.read_text(errors="replace") if p.exists() else ""

    def stop(self, out):
        if self.alive():
            os.killpg(self.proc.pid, signal.SIGTERM)
            try:
                self.proc.wait(30)
            except subprocess.TimeoutExpired:
                os.killpg(self.proc.pid, signal.SIGKILL)
                self.proc.wait()


class Android:
    pkg = "chat.simplex.app"

    def __init__(self, out):
        self.logcat = None

    def adb(self, *args, **kw):
        return run("adb", *args, **kw)

    def sh(self, cmd, **kw):
        return self.adb("shell", cmd, **kw).stdout

    def install(self, apk, alice, out):
        self.adb("uninstall", self.pkg, check=False)
        self.adb("install", "-t", "-g", apk)
        for f in alice.glob("simplex_v1_*"):
            if f.is_file():
                name = "files" + f.name[len("simplex_v1"):]
                with open(f, "rb") as src:
                    subprocess.run(["adb", "shell", f"run-as {self.pkg} sh -c 'cat > {name}'"], stdin=src, check=True)
        prefs = ("<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n<map>\n"
                 "<string name=\"NetworkSMPProxyMode\">Never</string>\n"
                 "<boolean name=\"PrivacyDeliveryReceiptsSet\" value=\"true\" />\n"
                 "</map>\n")
        subprocess.run(["adb", "shell", f"run-as {self.pkg} sh -c 'mkdir -p shared_prefs && cat > shared_prefs/{self.pkg}.SIMPLEX_APP_PREFS.xml'"], input=prefs.encode(), check=True)
        (out / "app-files.txt").write_text(self.sh(f"run-as {self.pkg} ls -la", check=False))

    def start(self, out):
        self.adb("logcat", "-c", check=False)
        self.logcat = subprocess.Popen(["adb", "logcat", "-v", "threadtime"], stdin=subprocess.DEVNULL, stdout=open(out / "logcat.txt", "ab"), stderr=subprocess.STDOUT, start_new_session=True)
        activity = self.sh(f"cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER {self.pkg}").strip().splitlines()[-1]
        self.adb("shell", "am", "start", "-W", "-n", activity)
        deadline = time.time() + 90
        while True:
            pid = self.sh(f"pidof {self.pkg}", check=False).strip()
            if pid:
                self.pid = int(pid.split()[0])
                return self.pid
            if time.time() > deadline:
                raise RuntimeError("no app process")
            time.sleep(1)

    def alive(self):
        return self.sh(f"pidof {self.pkg}", check=False).strip().split()[:1] == [str(self.pid)]

    def status(self):
        return parse_status(self.sh(f"cat /proc/{self.pid}/status"))

    def rss(self):
        return self.status().get("VmRSS", 0)

    def cpu(self):
        return parse_stat_cpu(self.sh(f"cat /proc/{self.pid}/stat"), 100)

    def reset_peak(self):
        self.sh(f"echo 5 > /proc/{self.pid}/clear_refs")

    def sample(self, out, mark):
        text = self.adb("exec-out", "cat", f"/proc/{self.pid}/smaps").stdout
        (out / f"smaps-{mark}.txt").write_text(text)
        (out / f"meminfo-{mark}.txt").write_text(self.sh(f"dumpsys meminfo {self.pkg}", check=False))
        return parse_smaps(text)

    def shot(self, out, name):
        tmp = out / "screenshot"
        shutil.rmtree(tmp, ignore_errors=True)
        tmp.mkdir()
        self.adb("emu", "screenrecord", "screenshot", tmp, check=False)
        for _ in range(20):
            pngs = [p for p in tmp.glob("*.png") if p.stat().st_size > 0]
            if pngs:
                pngs[0].rename(out / f"{name}.png")
                break
            time.sleep(0.5)
        shutil.rmtree(tmp, ignore_errors=True)

    def gc_lines(self, out):
        return ""

    def stop(self, out):
        self.adb("shell", "am", "force-stop", self.pkg, check=False)
        if self.logcat:
            self.logcat.terminate()
            self.logcat = None


class Ios:
    bundle = "chat.simplex.app"
    group = "group.chat.simplex.app"

    def __init__(self, out):
        self.udid = os.environ["SIM_UDID"]
        self.tool = os.environ["USAGE_TOOL"]
        self.logs = None

    def simctl(self, *args, **kw):
        return run("xcrun", "simctl", *args, **kw)

    def install(self, app, alice, out):
        self.app, self.alice = app, alice
        self.seed(out)

    def seed(self, out):
        self.simctl("uninstall", self.udid, self.bundle, check=False)
        self.simctl("install", self.udid, self.app)
        self.container = container = Path(self.simctl("get_app_container", self.udid, self.bundle, self.group).stdout.strip())
        prefs = container / "Library" / "Preferences" / self.group
        self.simctl("spawn", self.udid, "defaults", "delete", prefs, check=False)
        for p in container.glob("simplex_v1*"):
            shutil.rmtree(p) if p.is_dir() else p.unlink()
        for f in self.alice.glob("simplex_v1_*"):
            if f.is_file():
                shutil.copy2(f, container / f.name)
        (out / "app-files.txt").write_text("\n".join(sorted(str(p.relative_to(container)) for p in container.rglob("*"))))
        self.simctl("spawn", self.udid, "defaults", "write", prefs, "networkSMPProxyMode", "-string", "never")
        self.simctl("spawn", self.udid, "defaults", "write", prefs, "storeDBPassphrase", "-bool", "false")
        self.simctl("spawn", self.udid, "defaults", "write", self.bundle, "privacyDeliveryReceiptsSet", "-bool", "true")

    def start(self, out):
        self.logs = subprocess.Popen(["xcrun", "simctl", "spawn", self.udid, "log", "stream", "--level", "debug", "--style", "compact", "--predicate", 'process == "SimpleX"'], stdin=subprocess.DEVNULL, stdout=open(out / "app.log", "ab"), stderr=subprocess.STDOUT, start_new_session=True)
        for args, env in (([f"--stderr={out / 'stderr.txt'}"], {"SIMCTL_CHILD_GHCRTS": "-S"}), ([], {})):
            launched = time.time()
            r = self.simctl("launch", *args, self.udid, self.bundle, env={**os.environ, **env})
            self.pid = int(r.stdout.strip().rsplit(":", 1)[1])
            time.sleep(15)
            alive = self.alive()
            others = [str(p.parent) for p in self.container.parent.glob("*/simplex_v1_chat.db") if p.parent != self.container and p.stat().st_mtime >= launched]
            with open(out / "launches.txt", "a") as f:
                f.write(f"launch {args} {env}: alive {alive}, databases created in other group containers: {others}\n")
            if alive and not others:
                return self.pid
            self.simctl("terminate", self.udid, self.bundle, check=False)
            self.seed(out)
        raise RuntimeError(f"the app did not open the database in {self.container}")

    def usage(self):
        return json.loads(run(self.tool, self.pid).stdout)

    def alive(self):
        return run(self.tool, self.pid, check=False).returncode == 0

    def status(self):
        u = self.usage()
        return {"VmRSS": u["phys_footprint"], "resident_size": u["resident_size"], "lifetime_max_phys_footprint": u["lifetime_max_phys_footprint"]}

    def rss(self):
        return self.usage()["phys_footprint"]

    def cpu(self):
        return self.usage()["cpu_s"]

    def reset_peak(self):
        pass

    def sample(self, out, mark):
        text = run("sudo", "footprint", self.pid, check=False).stdout
        (out / f"footprint-{mark}.txt").write_text(text)
        vmmap = run("sudo", "vmmap", "-summary", self.pid, check=False).stdout
        (out / f"vmmap-{mark}.txt").write_text(vmmap)
        (out / f"threads-{mark}.txt").write_text(run("ps", "-M", "-p", self.pid, check=False).stdout)
        return {"footprint_categories": footprint_categories(text), "vmmap_regions": vmmap_regions(vmmap)}

    def shot(self, out, name):
        self.simctl("io", self.udid, "screenshot", out / f"{name}.png", check=False)

    def gc_lines(self, out):
        p = out / "stderr.txt"
        return p.read_text(errors="replace") if p.exists() else ""

    def stop(self, out):
        (out / "ps-time.txt").write_text(run("ps", "-o", "time=", "-p", self.pid, check=False).stdout + json.dumps(self.usage() if self.alive() else {}))
        self.simctl("terminate", self.udid, self.bundle, check=False)
        if self.logs:
            self.logs.terminate()
            self.logs = None


UNITS = {"": 1, "B": 1, "K": 1024, "KB": 1024, "M": 1024**2, "MB": 1024**2, "G": 1024**3, "GB": 1024**3}


def size(text):
    m = re.fullmatch(r"([\d.]+)\s*([KMG]?B?)", text.strip())
    return round(float(m.group(1)) * UNITS[m.group(2)]) if m else None


def footprint_categories(text):
    out = {}
    for line in text.splitlines():
        m = re.match(r"^\s*([\d.]+ [KMG]?B)\s+([\d.]+ [KMG]?B)\s+([\d.]+ [KMG]?B)\s+(\d+)\s+(.+)$", line)
        if m:
            out[m.group(5).strip()] = size(m.group(1).replace(" ", ""))
    return out


def vmmap_regions(text):
    out = {}
    num = r"(\d[\d.]*[KMG]?)"
    for line in text.splitlines():
        m = re.match(r"Physical footprint( \(peak\))?:\s+(\S+)", line)
        if m:
            out["peak footprint" if m.group(1) else "footprint"] = size(m.group(2))
            continue
        m = re.match(rf"^(\S.*?)\s+{num}\s+{num}\s+{num}\s+{num}\s", line)
        if m and not line.startswith(("REGION", "=", " ")):
            out[m.group(1).strip()] = {"virtual": size(m.group(2)), "resident": size(m.group(3)), "dirty": size(m.group(4)), "swapped": size(m.group(5))}
    return out


def gc_stats(text):
    rows = []
    for line in text.splitlines():
        m = re.match(r"^\s*(\d+)\s+(\d+)\s+(\d+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+\d+\s+\d+\s+\(Gen:\s*(\d+)\)", line)
        if m:
            rows.append({"alloc": int(m.group(1)), "live": int(m.group(3)), "gc_cpu": float(m.group(4)), "gc_elapsed": float(m.group(5)), "cpu": float(m.group(6)), "gen": int(m.group(8))})
    if not rows:
        return None
    minor = [r for r in rows if r["gen"] == 0]
    major = [r for r in rows if r["gen"] > 0]
    return {"gcs": len(rows), "minor": len(minor), "major": len(major), "allocated": sum(r["alloc"] for r in rows),
            "gc_cpu": round(sum(r["gc_cpu"] for r in rows), 3), "gc_elapsed": round(sum(r["gc_elapsed"] for r in rows), 3),
            "max_minor_pause": max((r["gc_elapsed"] for r in minor), default=0), "max_major_pause": max((r["gc_elapsed"] for r in major), default=0),
            "last_major_live": major[-1]["live"] if major else None, "cpu_at_last_gc": rows[-1]["cpu"]}


async def wait_idle(platform, secs, window=10, limit=0.5):
    started = time.time()
    quiet = 0
    while time.time() - started < secs:
        a = await asyncio.to_thread(platform.cpu)
        await asyncio.sleep(window)
        b = await asyncio.to_thread(platform.cpu)
        quiet = quiet + 1 if b - a < limit else 0
        if quiet >= 2:
            return round(time.time() - started, 1)
    return None


async def sample(platform, out, mark, t0):
    s = {"mark": mark, "t": round(time.time() - t0, 1)}
    s["status"] = await asyncio.to_thread(platform.status)
    s["cpu_s"] = await asyncio.to_thread(platform.cpu)
    s["memory"] = await asyncio.to_thread(platform.sample, out, mark.replace(" ", "-"))
    await asyncio.to_thread(platform.shot, out, mark.replace(" ", "-"))
    log(f"{mark}: RSS {s['status'].get('VmRSS', 0) / 2**20:.1f} MiB, CPU {s['cpu_s']:.1f} s")
    return s


async def watch_peak(platform, stop, series, t0):
    peak = 0
    while not stop.is_set():
        try:
            rss = await asyncio.to_thread(platform.rss)
        except Exception:
            break
        peak = max(peak, rss)
        series.append((round(time.time() - t0, 1), rss))
        await asyncio.sleep(0.5)
    return peak


async def receive(platform, b, out, label, sends, t0, window=None):
    await asyncio.to_thread(platform.reset_peak)
    stop = asyncio.Event()
    series = []
    watcher = asyncio.create_task(watch_peak(platform, stop, series, t0))
    cpu0 = await asyncio.to_thread(platform.cpu)
    rcvd0 = b.rcvd
    started = time.time()
    for i, (contact, text) in enumerate(sends):
        while window and i - (b.rcvd - rcvd0) >= window and time.time() - started < 900:
            if b.rcvd == rcvd0 and time.time() - started > 180:
                raise RuntimeError(f"{label}: no receipt in 180 s")
            await asyncio.sleep(0.1)
        await b.cmd(f"@{contact} {text}")
    sent_s = time.time() - started
    expect = len(sends)
    last, last_change = b.rcvd, time.time()
    while b.rcvd - rcvd0 < expect and time.time() - started < 900:
        if b.rcvd != last:
            last, last_change = b.rcvd, time.time()
        elif time.time() - last_change > 120:
            break
        await asyncio.sleep(0.2)
    received_s = time.time() - started
    idle = await wait_idle(platform, 180)
    stop.set()
    peak = await watcher
    status = await asyncio.to_thread(platform.status)
    cpu1 = await asyncio.to_thread(platform.cpu)
    r = {"messages": expect, "window": window, "receipts": b.rcvd - rcvd0, "peer_statuses": dict(b.statuses), "sent_s": round(sent_s, 1), "received_s": round(received_s, 1), "idle_after_s": idle,
         "peak_rss_sampled": peak, "status": status, "cpu_s": round(cpu1 - cpu0, 2), "rss_series": series}
    log(f"{label}: {r['receipts']} of {expect} receipts in {received_s:.1f} s, peak {peak / 2**20:.1f} MiB, HWM {status.get('VmHWM', 0) / 2**20:.1f} MiB, CPU {r['cpu_s']} s")
    return r


async def session(platform, server, work, out, k, variant, app, names):
    sess = work / f"s{k}"
    shutil.rmtree(sess, ignore_errors=True)
    shutil.copytree(work / "checkpoint", sess)
    sout = out / f"{k:02d}-{variant}"
    sout.mkdir(parents=True)
    result = {"variant": variant, "order": k, "app": str(app), "contacts": len(names), "messages": MESSAGES, "samples": []}
    b = Chat("bob", sess / "bob", 5226, sout, server)
    b.names = list(names)
    await b.start()
    try:
        await asyncio.to_thread(platform.install, app, sess / "alice", sout)
        t0 = time.time()
        result["pid"] = await asyncio.to_thread(platform.start, sout)
        result["idle_after_start_s"] = await wait_idle(platform, 300)
        result["samples"].append(await sample(platform, sout, "started", t0))
        await asyncio.sleep(REST_S)
        result["samples"].append(await sample(platform, sout, "rest", t0))
        result["r1"] = await receive(platform, b, sout, "r1", [(names[0], f"r1 {i}") for i in range(MESSAGES)], t0, window=100)
        result["samples"].append(await sample(platform, sout, "r1 end", t0))
        await asyncio.sleep(AFTER_S)
        result["samples"].append(await sample(platform, sout, "after r1", t0))
        result["r2"] = await receive(platform, b, sout, "r2", [(n, "r2") for n in names], t0)
        result["samples"].append(await sample(platform, sout, "r2 end", t0))
        await asyncio.sleep(AFTER_S)
        result["samples"].append(await sample(platform, sout, "after r2", t0))
        result["alive"] = await asyncio.to_thread(platform.alive)
    except Exception as e:
        result["error"] = repr(e)
        log(f"session {k} {variant} failed: {e!r}")
    finally:
        await asyncio.to_thread(platform.stop, sout)
        await b.stop()
        result["gc"] = gc_stats(platform.gc_lines(sout))
        result["peer_statuses"] = b.statuses
        (sout / "result.json").write_text(json.dumps(result, indent=1))
        shutil.rmtree(sess, ignore_errors=True)
    return result


async def main():
    kind, work, out = sys.argv[1], Path(sys.argv[2]).resolve(), Path(sys.argv[3]).resolve()
    variants = [a.split("=", 1) for a in sys.argv[4:]]
    work.mkdir(parents=True, exist_ok=True)
    out.mkdir(parents=True, exist_ok=True)
    server_proc, server = start_server(work)
    log(f"SMP server {server}")
    try:
        names = await make_checkpoint(work, server)
        platform = {"desktop": Desktop, "android": Android, "ios": Ios}[kind](out)
        results = []
        for k, (variant, app) in enumerate(variants, 1):
            log(f"session {k}: {variant} {app}")
            results.append(await session(platform, server, work, out, k, variant, app, names))
        (out / "results.json").write_text(json.dumps(results, indent=1))
    finally:
        server_proc.terminate()
    if any("error" in r for r in results):
        sys.exit(1)


asyncio.run(main())
