import json
import pathlib
import re
import sys

TEST_LINE = re.compile(r"SXMEASURE \[(?P<name>[^\]]+)\] (?P<text>.*)$")
RECORD = re.compile(r"^(?P<stage>.*) \| footprint (?P<footprint>[\d.]+) MB, peak since last (?P<since>[\d.]+) MB, process peak (?P<peak>[\d.]+) MB, limit remaining (?P<remaining>[\d.]+) MB$")
PROBE = re.compile(r"^probe (?P<mib>\d+) MiB \| footprint (?P<footprint>[\d.]+) MB, limit remaining (?P<remaining>[\d.]+) MB$")
SYSLOG_PROBE = re.compile(r"SXMEASURE (probe \d+ MiB \| .*)$")
JETSAM = re.compile(r"memorystatus|jetsam|per-process-limit|EXC_RESOURCE", re.IGNORECASE)
PICTURES = ["baseline-48mp.jpg", "progressive-24mp.jpg", "noise-20mb.png", "uncompressed-24mp.tiff"]
PROBES = ["probe", "probe slowly"]


def test_lines(folder):
    lines = {}
    for path in sorted(folder.rglob("*")):
        if path.is_file() and path.suffix in (".log", ".txt") and path.name != "syslog.txt":
            for line in path.read_text(errors="replace").splitlines():
                match = TEST_LINE.search(line)
                if match:
                    lines.setdefault(path, []).append((match["name"], match["text"]))
    return max(lines.values(), key=len, default=[])


def share_result(texts):
    outcome = next((t.split(": ", 1)[1] for t in texts if t.startswith("outcome")), None)
    host = [t[len("host: "):] for t in texts if t.startswith("host: ")]
    extension = [t[len("extension: "):] for t in texts if t.startswith("extension: ")]
    log = host[1:] if len(host) > 1 else extension
    records = [m.groupdict() for m in map(RECORD.match, log) if m]
    probes = [m.groupdict() for m in map(PROBE.match, log) if m]
    started = next((r for r in records if r["stage"].startswith("extension started on ")), None)
    opening = next((r for r in records if r["stage"].startswith("opening ")), None)
    peak = max([max(float(r["peak"]), float(r["since"])) for r in records] + [float(p["footprint"]) for p in probes], default=None)
    limits = {round(float(r["footprint"]) + float(r["remaining"])) for r in records + probes if float(r["remaining"]) > 0}
    return {
        "outcome": outcome,
        "device": started["stage"][len("extension started on "):] if started else None,
        "startMB": float(started["footprint"]) if started else None,
        "beforeDecodeMB": float(opening["footprint"]) if opening else None,
        "peakMB": peak,
        "increaseMB": round(peak - float(opening["footprint"]), 1) if peak is not None and opening else None,
        "limitMB": sorted(limits),
        "probeLastMiB": int(probes[-1]["mib"]) if probes else None,
        "probeLastFootprintMB": float(probes[-1]["footprint"]) if probes else None,
        "stages": [r["stage"] for r in records],
        "alerts": [t for t in texts if t.startswith("alert: ")],
        "target": next((t for t in texts if t.startswith("share target: ")), None),
    }


def syslog(folder):
    probes, jetsam = [], []
    for path in folder.rglob("syslog.txt"):
        for line in path.read_text(errors="replace").splitlines():
            match = SYSLOG_PROBE.search(line)
            if match:
                probes.append(match[1])
            elif JETSAM.search(line):
                jetsam.append(line.strip())
    return {"lastProbe": probes[-1] if probes else None, "probeLines": len(probes), "jetsam": jetsam[-40:]}


def main():
    folder = pathlib.Path(sys.argv[1])
    simulator = "--simulator" in sys.argv[2:]
    lines = test_lines(folder)
    texts = {}
    for name, text in lines:
        texts.setdefault(name, []).append(text)
    result = {
        "device": next((t for t in texts.get("device", [])), None),
        "shares": {name: share_result(texts.get(name, [])) for name in PICTURES + PROBES},
        "syslog": syslog(folder),
    }
    print(json.dumps(result, indent=2))
    print()
    print("| share | outcome | start MB | before decode MB | peak MB | increase MB | limit MB | probe last MiB |")
    print("|---|---|---|---|---|---|---|---|")
    for name, share in result["shares"].items():
        print(f"| {name} | {share['outcome']} | {share['startMB']} | {share['beforeDecodeMB']} | {share['peakMB']} | {share['increaseMB']} | {', '.join(map(str, share['limitMB']))} | {share['probeLastMiB']} |")
    errors = []
    for name in PICTURES + PROBES[:1]:
        share = result["shares"][name]
        if share["outcome"] is None:
            errors.append(f"{name}: no outcome")
        elif share["device"] is None:
            errors.append(f"{name}: the extension recorded no start ({share['outcome']})")
    if simulator:
        errors += [f"{name}: {result['shares'][name]['outcome']}" for name in PICTURES if result["shares"][name]["outcome"] != "sent"]
        errors += [f"{name}: {result['shares'][name]['outcome']}" for name in PROBES if result["shares"][name]["outcome"] != "probe stopped without termination"]
    for error in errors:
        print(f"error: {error}")
    sys.exit(1 if errors else 0)


main()
