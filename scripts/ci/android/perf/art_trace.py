#!/usr/bin/env python3

# Reads an ART method trace (am profile with --sampling, streaming or not) and attributes the sampled wall time of each
# thread to its stacks: per category, per innermost method, and per app method with its most frequent caller.
# Usage: art_trace.py <.trace> [<out .json>]   prints a summary; writes the full result as JSON

import json
import struct
import sys
from collections import Counter, defaultdict

MAGIC = 0x574F4C53

CORE_NATIVE = {
    "chatMigrateInit", "chatCloseStore", "chatSendCmdRetry", "chatSendRemoteCmdRetry", "chatRecvMsg", "chatParseMarkdown",
    "chatParseServer", "chatParseUri", "chatPasswordHash", "chatValidName", "chatParseBadgeCode", "chatJsonLength",
    "chatWriteFile", "chatReadFile", "chatEncryptFile", "chatDecryptFile", "chatResizeImageUri", "chatResizeImage",
    "chatResizeImageFileUri", "chatResizeImageFile", "chatResizeImageFdUri", "chatResizeImageFd", "initHS",
}
# innermost methods of a thread that waits: its time is idle, not work
IDLE = {
    "android.os.MessageQueue.nativePollOnce", "java.lang.Object.wait", "sun.misc.Unsafe.park", "jdk.internal.misc.Unsafe.park",
    "java.lang.Thread.sleep", "chat.simplex.common.platform.CoreKt.chatRecvMsgWait", "libcore.io.Linux.poll",
    "java.lang.ref.ReferenceQueue.remove",
}


def parse(path):
    with open(path, "rb") as f:
        data = f.read()
    methods, threads = {}, {}
    summary = {}
    records = []
    if data[:4] == b"*ver":
        end = data.index(b"*end\n") + 5
        section = None
        for line in data[:end].decode("utf-8", "replace").split("\n"):
            if line.startswith("*"):
                section = line[1:]
                continue
            if section == "version" and "=" in line:
                k, v = line.split("=", 1)
                summary[k] = v
            elif section == "threads" and line:
                tid, name = line.split("\t", 1)
                threads[int(tid)] = name
            elif section == "methods" and line:
                parts = line.split("\t")
                methods[int(parts[0], 16)] = parts[1:]
        body = data[end:]
        magic, version, offset, _start, rec_size = struct.unpack_from("<IHHQH", body, 0)
        assert magic == MAGIC, "no SLOW header after the text"
        pos = offset
        while pos + rec_size <= len(body):
            records.append(body[pos:pos + rec_size])
            pos += rec_size
        streaming = False
    else:
        magic, version, offset, _start, rec_size = struct.unpack_from("<IHHQH", data, 0)
        assert magic == MAGIC, "not an ART method trace"
        streaming = True
        pos = offset
        while pos + 2 <= len(data):
            tid = struct.unpack_from("<H", data, pos)[0]
            if tid == 0:
                op = data[pos + 2]
                if op == 1:
                    n = struct.unpack_from("<H", data, pos + 3)[0]
                    line = data[pos + 5:pos + 5 + n].decode("utf-8", "replace").rstrip("\n")
                    parts = line.split("\t")
                    methods[int(parts[0], 16)] = parts[1:]
                    pos += 5 + n
                elif op == 2:
                    t, n = struct.unpack_from("<HH", data, pos + 3)
                    threads[t] = data[pos + 7:pos + 7 + n].decode("utf-8", "replace")
                    pos += 7 + n
                elif op == 3:
                    n = struct.unpack_from("<I", data, pos + 3)[0]
                    text = data[pos + 7:pos + 7 + n].decode("utf-8", "replace")
                    section = None
                    for line in text.split("\n"):
                        if line.startswith("*"):
                            section = line[1:]
                        elif section == "version" and "=" in line:
                            k, v = line.split("=", 1)
                            summary[k] = v
                        elif section == "threads" and line and "\t" in line:
                            t2, name = line.split("\t", 1)
                            threads.setdefault(int(t2), name)
                    pos += 7 + n
                else:
                    raise ValueError(f"unknown op {op} at {pos}")
            else:
                records.append(data[pos:pos + rec_size])
                pos += rec_size
    dual = rec_size >= 14
    events = []
    for r in records:
        tid, value, t1 = struct.unpack_from("<HII", r, 0)
        wall = struct.unpack_from("<I", r, 10)[0] if dual else t1
        events.append((tid, value & ~3, value & 3, wall))
    return {"methods": methods, "threads": threads, "summary": summary, "events": events, "streaming": streaming, "version": version}


def name_of(methods, mid):
    m = methods.get(mid)
    if not m:
        return f"0x{mid:x}"
    cls = m[0].replace("/", ".")
    return f"{cls}.{m[1]}"


def work_category(stack):
    for frame in reversed(stack):
        cls, _, meth = frame.rpartition(".")
        if cls == "chat.simplex.common.platform.CoreKt" and meth in CORE_NATIVE:
            return "core: " + meth
    for frame in reversed(stack):
        if frame.startswith("kotlinx.serialization."):
            return "JSON"
        if frame.startswith(("android.graphics.BitmapFactory", "android.graphics.ImageDecoder", "android.graphics.Bitmap.compress")) or ".base64ToBitmap" in frame or ".decodeBitmap" in frame:
            return "images"
        if frame.startswith(("android.text.", "android.graphics.text.", "androidx.compose.ui.text.", "android.graphics.Paint.")):
            return "text"
        if frame.startswith(("android.util.Log.", "chat.simplex.common.platform.Log")):
            return "log"
        if frame.startswith("dalvik.system.VMRuntime.runHeapTasks") or frame.startswith("java.lang.Daemons$HeapTaskDaemon"):
            return "GC"
    top = stack[-1] if stack else ""
    for prefix, cat in [
        ("androidx.compose.runtime.", "compose runtime"),
        ("androidx.compose.ui.", "compose ui"),
        ("androidx.compose.foundation.", "compose ui"),
        ("androidx.compose.material", "compose ui"),
        ("androidx.compose.animation", "compose ui"),
        ("chat.simplex.", "app code"),
        ("kotlinx.coroutines.", "coroutines"),
        ("android.view.", "android view"),
        ("android.graphics.", "android graphics"),
    ]:
        if top.startswith(prefix):
            return cat
    return "other: " + ".".join(top.split(".")[:2])


def phase(stack):
    in_frame = any(f == "android.view.Choreographer.doFrame" for f in stack)
    has = lambda *ps: any(f.startswith(ps) for f in stack)
    if in_frame:
        if has("androidx.compose.runtime.Recomposer", "androidx.compose.runtime.ComposerImpl"):
            return "frame: composition"
        if has("androidx.compose.ui.platform.AndroidComposeView.measureAndLayout", "androidx.compose.ui.platform.AndroidComposeView.onMeasure",
               "androidx.compose.ui.platform.AndroidComposeView.onLayout", "android.view.ViewRootImpl.performMeasure", "android.view.ViewRootImpl.performLayout",
               "android.view.ViewRootImpl.measureHierarchy"):
            return "frame: measure and layout"
        if has("android.view.ViewRootImpl.performDraw", "android.view.ViewRootImpl.draw", "androidx.compose.ui.platform.AndroidComposeView.dispatchDraw"):
            return "frame: draw"
        if has("android.view.ViewRootImpl$ViewPostImeInputStage", "android.view.ViewRootImpl.deliverInputEvent", "android.view.ViewRootImpl$InputStage"):
            return "frame: input"
        if has("androidx.compose.ui.platform.AndroidUiDispatcher", "kotlinx.coroutines."):
            return "frame: coroutines"
        return "frame: other"
    if has("android.view.InputEventReceiver.dispatchInputEvent", "android.view.ViewRootImpl$WindowInputEventReceiver"):
        return "input"
    if has("androidx.compose.ui.platform.AndroidUiDispatcher"):
        return "compose dispatcher"
    if has("kotlinx.coroutines.DispatchedTask.run", "kotlinx.coroutines.android.HandlerContext"):
        return "coroutines on main"
    if has("android.app.ActivityThread.handleBindApplication", "android.app.ActivityThread.performLaunchActivity",
           "android.app.ActivityThread.handleResumeActivity", "android.app.ActivityThread.handleStartActivity"):
        return "app and activity start"
    return "other"


def group_of(name, tid, main_tid):
    if tid == main_tid or name == "main":
        return "main"
    if name.startswith("DefaultDispatch"):
        return "coroutine workers"
    if name == "HeapTaskDaemon":
        return "GC daemon"
    return "other threads"


def analyse(path):
    t = parse(path)
    methods, threads, events = t["methods"], t["threads"], t["events"]
    if not events:
        return {"error": "no records", "summary": t["summary"]}
    t0 = min(e[3] for e in events)
    t_end = max(e[3] for e in events)
    main_tid = next((tid for tid, n in threads.items() if n == "main"), None)
    stacks = defaultdict(list)
    last = {}
    by_group = defaultdict(lambda: {"busy_us": 0, "idle_us": 0, "work": Counter(), "phase": Counter(), "self": Counter(), "app": Counter(), "caller": defaultdict(Counter), "core_calls": Counter()})
    names_cache = {}

    def nm(mid):
        if mid not in names_cache:
            names_cache[mid] = name_of(methods, mid)
        return names_cache[mid]

    def account(tid, until):
        if tid not in last:
            return
        dt = until - last[tid]
        stack = [nm(m) for m in stacks[tid]]
        if dt <= 0 or not stack:
            return
        g = by_group[group_of(threads.get(tid, ""), tid, main_tid)]
        if stack[-1] in IDLE:
            g["idle_us"] += dt
            return
        g["busy_us"] += dt
        g["work"][work_category(stack)] += dt
        if group_of(threads.get(tid, ""), tid, main_tid) == "main":
            g["phase"][phase(stack)] += dt
        g["self"][stack[-1]] += dt
        seen = set()
        for i, f in enumerate(stack):
            if f.startswith("chat.simplex.") and f not in seen:
                seen.add(f)
                g["app"][f] += dt
                if i > 0:
                    g["caller"][f][stack[i - 1]] += dt

    for tid, mid, action, wall in events:
        if last.get(tid) != wall:
            account(tid, wall)
            last[tid] = wall
        st = stacks[tid]
        if action == 0:
            st.append(mid)
            name = nm(mid)
            cls, _, meth = name.rpartition(".")
            if cls == "chat.simplex.common.platform.CoreKt" and meth in CORE_NATIVE:
                g = by_group[group_of(threads.get(tid, ""), tid, main_tid)]
                g["core_calls"][meth] += 1
        else:
            while st:
                popped = st.pop()
                if popped == mid:
                    break
    for tid in list(last):
        account(tid, t_end)

    result = {"trace": {"streaming": t["streaming"], "duration_ms": (t_end - t0) / 1000, "threads": len(threads), "methods": len(methods), "summary": {k: v for k, v in t["summary"].items() if k in ("clock", "data-file-overflow", "elapsed-time-usec")}}, "groups": {}}
    for gname, g in by_group.items():
        result["groups"][gname] = {
            "busy_ms": round(g["busy_us"] / 1000, 1),
            "idle_ms": round(g["idle_us"] / 1000, 1),
            "work_ms": {k: round(v / 1000, 1) for k, v in g["work"].most_common()},
            "phase_ms": {k: round(v / 1000, 1) for k, v in g["phase"].most_common()},
            "top_self_ms": [[k, round(v / 1000, 1)] for k, v in g["self"].most_common(25)],
            "top_app_ms": [[k, round(v / 1000, 1), (g["caller"][k].most_common(1) or [["", 0]])[0][0]] for k, v in g["app"].most_common(30)],
            "core_calls": dict(g["core_calls"]),
        }
    return result


def main():
    res = analyse(sys.argv[1])
    if len(sys.argv) > 2:
        with open(sys.argv[2], "w") as f:
            json.dump(res, f, indent=1)
    print(json.dumps({"trace": res.get("trace"), "groups": {g: {"busy_ms": v["busy_ms"], "work_ms": dict(list(v["work_ms"].items())[:8])} for g, v in res.get("groups", {}).items()}}, indent=1))


if __name__ == "__main__":
    main()
