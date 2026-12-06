import json
import pathlib
import re
import sys

ANIMATION = re.compile(r"^animation (?P<gif>\S+), (?P<bytes>\d+) bytes, box (?P<box>\d+x\d+)")
OPEN = re.compile(r"^open animations (?P<count>\d+)(, frames of (?P<frame>\d+ x \d+))?: VmRSS (?P<rss>-?\d+) MiB(, VmHWM (?P<hwm>-?\d+) MiB)?")
FAILED = re.compile(r"not opened|not decoded|CANNOT LINK|cannot locate|not found|exec format|Segmentation|Aborted|FORTIFY")
PROPERTY = re.compile(r"^(ro\.[\w.]+): (.*)$")


def main():
    lines = pathlib.Path(sys.argv[1]).read_text(errors="replace").splitlines()
    result = {"properties": {}, "animations": {}, "failures": []}
    gif = None
    for line in lines:
        line = line.strip()
        if match := PROPERTY.match(line):
            result["properties"][match[1]] = match[2]
        elif line.startswith("density "):
            result["density"] = line
        elif line.startswith("MemTotal") or line.startswith("MemAvailable"):
            result.setdefault("memory", []).append(line)
        elif match := ANIMATION.match(line):
            gif = match["gif"]
            result["animations"][gif] = {"bytes": int(match["bytes"]), "box": match["box"], "counts": {}}
        elif gif and (match := OPEN.match(line)):
            result["animations"][gif]["counts"][int(match["count"])] = {"frame": match["frame"], "VmRSS": int(match["rss"]), "VmHWM": int(match["hwm"]) if match["hwm"] else None}
        elif FAILED.search(line):
            result["failures"].append(f"{gif}: {line}")
    print(json.dumps(result, indent=2))
    print()
    print("| animation | open | frame | VmRSS MiB | VmHWM MiB |")
    print("|---|---|---|---|---|")
    for gif, animation in result["animations"].items():
        for count, measured in animation["counts"].items():
            print(f"| {gif} | {count} | {measured['frame']} | {measured['VmRSS']} | {measured['VmHWM']} |")
    errors = [f"{gif}: counts {sorted(result['animations'].get(gif, {}).get('counts', {}))}" for gif in ("small-file.gif", "large-file.gif") if sorted(result["animations"].get(gif, {}).get("counts", {})) != [0, 1, 2, 3, 4, 5]]
    for error in errors + result["failures"]:
        print(f"error: {error}")
    sys.exit(1 if errors else 0)


main()
