import json
import pathlib
import re
import sys

TEST_LINE = re.compile(r"SXMEASURE \[(?P<name>[^\]]+)\] (?P<text>.*)$")
SYSLOG_LINE = re.compile(r"SimpleX SE[^\[]*\[(?P<pid>\d+)[\]:].*?SXMEASURE (?P<text>.*)$")
RECORD = re.compile(r"^(?P<stage>.*) \| footprint (?P<footprint>[\d.]+) MB, peak since last (?P<since>[\d.]+) MB, process peak (?P<peak>[\d.]+) MB, limit remaining (?P<remaining>[\d.]+) MB$")
PROBE = re.compile(r"^probe (?P<mib>\d+) MiB \| footprint (?P<footprint>[\d.]+) MB, limit remaining (?P<remaining>[\d.]+) MB$")
JETSAM = re.compile(r"(SimpleX SE|SimpleX-SE).*(memorystatus|jetsam|limit|EXC_RESOURCE|highwater|terminat|kill)|(memorystatus|jetsam|EXC_RESOURCE).*(SimpleX SE|SimpleX-SE)|per-process-limit", re.IGNORECASE)
PICTURES = ["baseline-48mp.jpg", "progressive-24mp.jpg", "noise-20mb.png", "uncompressed-24mp.tiff", "baseline-10mp.jpg", "progressive-12mp.jpg", "progressive-16mp.jpg", "rotated-12mp.jpg"]
SHARES = ["setup"] + [name for picture in PICTURES for name in (picture, "fit-" + picture)]
REFUSED = {"fit-progressive-24mp.jpg", "fit-uncompressed-24mp.tiff", "fit-progressive-16mp.jpg"}


def test_lines(folder):
    found = {}
    for path in sorted(folder.rglob("*")):
        if path.is_file() and path.suffix in (".log", ".txt") and path.name != "syslog.txt":
            lines = [(m["name"], m["text"]) for m in map(TEST_LINE.search, path.read_text(errors="replace").splitlines()) if m]
            if lines:
                found[path] = lines
    return max(found.values(), key=len, default=[])


def measures(log):
    records = [m.groupdict() for m in map(RECORD.match, log) if m]
    probes = [m.groupdict() for m in map(PROBE.match, log) if m]
    opening = next((r for r in records if r["stage"].startswith("opening ")), None)
    peak = max([max(float(r["peak"]), float(r["since"])) for r in records] + [float(p["footprint"]) for p in probes], default=None)
    limits = sorted({round(float(r["footprint"]) + float(r["remaining"])) for r in records + probes if float(r["remaining"]) > 0})
    return {
        "beforeDecodeMB": float(opening["footprint"]) if opening else None,
        "peakMB": peak,
        "increaseMB": round(peak - float(opening["footprint"]), 1) if peak is not None and opening else None,
        "limitMB": limits,
        "probeLast": f"{probes[-1]['mib']} MiB, footprint {probes[-1]['footprint']} MB" if probes else None,
        "stages": [r["stage"] for r in records],
        "records": [(r["stage"], float(r["footprint"]), float(r["since"])) for r in records],
        "completed": any(r["stage"] == "completing" for r in records),
    }


def session_name(log):
    for line in log:
        if line.startswith("probe started: probe from "):
            return "probe slowly"
        if line.startswith("probe started: "):
            return "probe"
        if line.startswith("opening shared file "):
            return line[len("opening shared file "):].split(" in ")[0]
    types = next((line.split(": ", 1)[1].split(" | ")[0] for line in log if line.startswith("item ")), "")
    if types.startswith("public.plain-text"):
        return "setup"
    return {"public.png": "noise-20mb.png", "public.tiff": "uncompressed-24mp.tiff"}.get(types.split(",")[0], f"picture of {types}")


def syslog_sessions(folder):
    sessions, jetsam = [], []
    for path in sorted(p for p in folder.rglob("*") if p.is_file() and (p.name == "syslog.txt" or p.suffix == ".syslog")):
        for line in path.read_text(errors="replace").splitlines():
            match = SYSLOG_LINE.search(line)
            if match:
                text = match["text"]
                if text.startswith("extension started on ") or not sessions or sessions[-1]["pid"] != match["pid"]:
                    sessions.append({"pid": match["pid"], "log": []})
                sessions[-1]["log"].append(text)
            elif JETSAM.search(line):
                jetsam.append(line.strip())
    named = {}
    for session in sessions:
        name = session_name(session["log"])
        named.setdefault(name, []).append({"pid": session["pid"], "lines": len(session["log"]), "last": session["log"][-1], **measures(session["log"])})
    return named, jetsam[-60:]


def main():
    folder = pathlib.Path(sys.argv[1])
    simulator = "--simulator" in sys.argv[2:]
    texts = {}
    for name, text in test_lines(folder):
        texts.setdefault(name, []).append(text)
    sessions, jetsam = syslog_sessions(folder)
    result = {"device": texts.get("device", [None])[0], "shares": {}, "syslogUnnamed": sessions.get(None, []), "jetsam": jetsam}
    for name in SHARES:
        lines = texts.get(name, [])
        label = [t[len("extension: "):] for t in lines if t.startswith("extension: ")]
        started = next((t for t in label if t.startswith("extension started on ")), None)
        result["shares"][name] = {
            "outcome": next((t.split(": ", 1)[1] for t in lines if t.startswith("outcome")), None),
            "host": next((t[len("host: "):] for t in lines if t.startswith("host: ")), None),
            "extension": started.split(" | ")[0][len("extension started on "):] if started else None,
            "alerts": [t for t in lines if t.startswith("alert: ")],
            "label": measures(label),
            "syslog": sessions.get(name, []),
        }
    print(json.dumps(result, indent=2))
    print()
    print("| share | outcome | source | before decode MB | peak MB | increase MB | limit MB | last probe | stages |")
    print("|---|---|---|---|---|---|---|---|---|")
    for name, share in result["shares"].items():
        for source, measured in [("label", share["label"])] + [(f"syslog pid {s['pid']}", s) for s in share["syslog"]]:
            print(f"| {name} | {share['outcome']} | {source} | {measured['beforeDecodeMB']} | {measured['peakMB']} | {measured['increaseMB']} | {', '.join(map(str, measured['limitMB']))} | {measured['probeLast']} | {len(measured['stages'])} |")
    for name, share in result["shares"].items():
        for s in share["syslog"]:
            print()
            print(f"### {name}, pid {s['pid']}: {share['outcome']}")
            print()
            print("| stage | footprint MB | peak since the previous record MB |")
            print("|---|---|---|")
            for stage, footprint, since in s["records"]:
                print(f"| {stage} | {footprint} | {since} |")
    errors = [f"{name}: no outcome" for name in SHARES if result["shares"][name]["outcome"] is None]
    errors += [f"{name}: the extension recorded no start in the label ({share['outcome']})" for name, share in result["shares"].items() if share["outcome"] and share["extension"] is None]
    if simulator:
        errors += [f"{name}: {result['shares'][name]['outcome']}" for name in SHARES if name not in REFUSED and result["shares"][name]["outcome"] != "sent"]
        errors += [f"{name}: {result['shares'][name]['outcome']}" for name in REFUSED if not (result["shares"][name]["outcome"] or "").startswith("refused with alert")]
        errors += [f"{name}: no unified log lines" for name in SHARES if not result["shares"][name]["syslog"]]
    for error in errors:
        print(f"error: {error}")
    sys.exit(1 if errors else 0)


main()
