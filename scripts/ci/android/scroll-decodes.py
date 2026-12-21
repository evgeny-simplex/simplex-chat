#!/usr/bin/env python3

import sys
from collections import defaultdict

DEPARTURE_SLACK_MS = 20.0


def value(text):
    return None if text == "-" else float(text)


def percentile(values, p):
    ordered = sorted(values)
    return ordered[((len(ordered) - 1) * p + 50) // 100] if ordered else None


def ms(number):
    return "-" if number is None else f"{number:.1f}"


def spread(values):
    return [ms(percentile(values, 50)), ms(percentile(values, 95)), ms(max(values) if values else None)]


def share(part, whole):
    return f"{100 * part / whole:.0f}%" if whole else "-"


def row(*cells):
    print("| " + " | ".join(str(cell) for cell in cells) + " |")


def table(title, *cells):
    print()
    print(title)
    print()
    row(*cells)
    print("|" + "---|" * len(cells))


class Appearance:
    def __init__(self, fields):
        self.row = int(fields[2])
        self.kind = fields[3]
        self.composed, self.shown, self.preview, self.picture, self.link, self.left = map(value, fields[4:10])


class Decode:
    def __init__(self, fields):
        self.lane = fields[2]
        self.row = int(fields[3])
        self.requested, self.started, self.ended = map(value, fields[4:7])


class Run:
    def __init__(self):
        self.end = 0.0
        self.memory_class = ""
        self.cpus = ""
        self.appearances = []
        self.decodes = []

    def prepare(self):
        self.kinds = {a.row: a.kind for a in self.appearances}
        self.appearances_of = defaultdict(list)
        for a in self.appearances:
            self.appearances_of[a.row].append(a)
        self.pictures = [d for d in self.decodes if d.lane == "pictures" and d.row >= 0]
        self.decodes_of = defaultdict(list)
        for d in self.pictures:
            self.decodes_of[d.row].append(d)

    def alive(self, row_index, time):
        return any(a.composed <= time and (a.left is None or a.left > time) for a in self.appearances_of[row_index])

    def gone_at(self, row_index, time):
        return max((a.left for a in self.appearances_of[row_index] if a.left is not None and a.left <= time), default=time)


def read(path):
    runs = {}
    with open(path) as lines:
        for line in lines:
            fields = [field.strip() for field in line.strip().rstrip("|").split("|")]
            if fields[0] not in ("WINDOW", "APPEAR", "DECODE"):
                continue
            run = runs.setdefault(fields[1], Run())
            if fields[0] == "WINDOW":
                run.end, run.memory_class, run.cpus = float(fields[2]), fields[3], fields[4]
            elif fields[0] == "APPEAR":
                run.appearances.append(Appearance(fields))
            else:
                run.decodes.append(Decode(fields))
    for run in runs.values():
        run.prepare()
    return runs


def lanes(runs):
    table("Decodes in each lane: the wait from the request to a worker, and the decode on it; a request dropped while waiting is not decoded.",
          "App", "Lane", "Requests", "Decoded", "Dropped while waiting", "Wait: median, ms", "p95, ms", "Max, ms",
          "Decode: median, ms", "p95, ms", "Max, ms", "Decodes running, mean")
    for name, run in runs.items():
        for lane in ("pictures", "previews"):
            requests = [d for d in run.decodes if d.lane == lane]
            if not requests:
                continue
            decoded = [d for d in requests if d.started is not None]
            row(name, lane, len(requests), len(decoded), len(requests) - len(decoded),
                *spread([d.started - d.requested for d in decoded]), *spread([d.ended - d.started for d in decoded]),
                f"{sum(d.ended - d.started for d in decoded) / run.end:.2f}" if run.end else "-")


def kinds(runs):
    table("Decode time of a chat picture by its kind, on a worker:", "App", "Picture", "Decodes", "Median, ms", "p95, ms", "Max, ms")
    for name, run in runs.items():
        for kind in sorted({run.kinds[d.row] for d in run.pictures}):
            times = [d.ended - d.started for d in run.pictures if d.started is not None and run.kinds[d.row] == kind]
            row(name, kind, len(times), *spread(times))


def concurrency(runs):
    table("Decodes running at once during the scroll, all lanes:", "App", "Mean", "Max", "None", "1", "2", "3 or more")
    for name, run in runs.items():
        events = []
        for d in run.decodes:
            if d.started is not None:
                start, end = max(d.started, 0.0), min(d.ended, run.end)
                if start < end:
                    events += [(start, 1), (end, -1)]
        events.sort()
        levels = defaultdict(float)
        running, last, highest = 0, 0.0, 0
        for time, change in events:
            levels[min(running, 3)] += time - last
            running += change
            last = time
            highest = max(highest, running)
        levels[0] += run.end - last
        mean = sum(level * time for level, time in levels.items()) / run.end if run.end else 0
        row(name, f"{mean:.2f}", highest, *(share(levels[level], run.end) for level in range(4)))


def shown(runs):
    table("Pictures shown after a decode: the time from the frame that first draws the row to the frame that first draws its picture, "
          "split by the state of the picture's decode; the whole wait and decode also count the time before the row was on screen.",
          "App", "Pictures shown", "From the cache", "Part", "Median, ms", "p95, ms", "Max, ms", "Share of the time on screen")
    for name, run in runs.items():
        appearances = [a for a in run.appearances if a.kind != "link preview" and a.shown is not None and a.picture is not None]
        parts = defaultdict(list)
        cached = 0
        for a in appearances:
            candidates = [d for d in run.decodes_of[a.row] if d.started is not None and a.composed <= d.ended <= a.picture]
            if not candidates:
                cached += 1
                continue
            d = max(candidates, key=lambda d: d.ended)
            s, p = a.shown, a.picture

            def overlap(start, end):
                return max(0.0, min(end, p) - max(start, s))

            parts["on screen to the picture"].append(p - s)
            parts["before the request"].append(overlap(s, d.requested))
            parts["waiting for a worker"].append(overlap(d.requested, d.started))
            parts["decoding"].append(overlap(d.started, d.ended))
            parts["from the decode's end to the frame"].append(overlap(d.ended, p))
            parts["whole wait, from the request"].append(d.started - d.requested)
            parts["whole decode"].append(d.ended - d.started)
        total = sum(parts["on screen to the picture"])
        for part, values in parts.items():
            row(name, len(appearances), cached, part, *spread(values), share(sum(values), total) if not part.startswith("whole") else "-")


def departures(runs):
    table("Rows that left before their picture was drawn, by the state of the picture's decode when the row left:",
          "App", "Rows", "Count", "No decode", "Dropped while waiting", "Wait until dropped: median, ms", "p95, ms", "Max, ms",
          "Decoding when the row left", "Decode left to run: median, ms", "p95, ms", "Max, ms", "Started after the row left", "Decoded, not yet drawn")
    for name, run in runs.items():
        for scope, on_screen in (("on screen", True), ("composed only", False)):
            states = defaultdict(list)
            count = 0
            for a in run.appearances:
                if a.kind == "link preview" or a.picture is not None or a.left is None or a.left > run.end or (a.shown is not None) != on_screen:
                    continue
                count += 1
                t = a.left
                candidates = [d for d in run.decodes_of[a.row] if d.requested <= t and d.ended >= t - DEPARTURE_SLACK_MS]
                if not candidates:
                    states["none"].append(0.0)
                    continue
                d = max(candidates, key=lambda d: d.requested)
                if d.started is None:
                    states["dropped"].append(d.ended - d.requested)
                elif d.started > t:
                    states["late"].append(d.started - t)
                elif d.ended > t:
                    states["decoding"].append(d.ended - t)
                else:
                    states["decoded"].append(t - d.ended)
            row(name, scope, count, len(states["none"]), len(states["dropped"]), *spread(states["dropped"]),
                len(states["decoding"]), *spread(states["decoding"]), len(states["late"]), len(states["decoded"]))


def waits(runs):
    table("The wait of chat pictures' decodes by the row's state:", "App", "Requests", "Count", "Wait: median, ms", "p95, ms", "Max, ms")
    for name, run in runs.items():
        groups = defaultdict(list)
        for d in run.pictures:
            if d.started is None:
                groups["row left while waiting: dropped, wait until the drop"].append(d.ended - d.requested)
            elif not run.alive(d.row, d.started):
                groups["row left while waiting: decoded anyway"].append(d.started - d.requested)
            elif not run.alive(d.row, d.ended):
                groups["row present at the decode's start, gone at its end"].append(d.started - d.requested)
            else:
                groups["row present until the decode's end"].append(d.started - d.requested)
        for group, values in sorted(groups.items()):
            row(name, group, len(values), *spread(values))


def wasted(runs):
    table("Worker time of chat pictures' decodes that ended after their row had left; the picture stays in the app's cache:",
          "App", "Decodes", "Ended after the row left", "Their time after the row left, s", "Share of all decode time",
          "Per decode: median, ms", "Max, ms")
    for name, run in runs.items():
        decoded = [d for d in run.pictures if d.started is not None]
        after = [d.ended - max(d.started, run.gone_at(d.row, d.ended)) for d in decoded if not run.alive(d.row, d.ended)]
        busy = sum(d.ended - d.started for d in decoded)
        row(name, len(decoded), len(after), f"{sum(after) / 1000:.1f}", share(sum(after), busy), *spread(after)[0::2])


def main(path):
    runs = read(path)
    if not runs:
        print("No decodes were recorded.")
        return
    for name, run in runs.items():
        print(f"{name}: scroll of {run.end / 1000:.1f} s, memory class {run.memory_class} MB, {run.cpus} CPUs.  ")
    lanes(runs)
    kinds(runs)
    concurrency(runs)
    shown(runs)
    waits(runs)
    departures(runs)
    wasted(runs)


if __name__ == "__main__":
    main(sys.argv[1])
