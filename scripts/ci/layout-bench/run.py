#!/usr/bin/env python3

import argparse
import json
import os
import re
import shlex
import subprocess
import sys
import time

ROWS = ["list40", "chat60", "list785", "chat1000", "list40c", "chat60c", "list785c", "chat1000c"]
HOSTILE = [f"{kind}{depth}" for kind in ["deep", "deepgrow", "deepshrink", "deepalt", "deepgrid", "deepsolve"] for depth in (50, 100, 200)]
RECORD_ENGINES = ["f1", "f1-kiwi", "f1-yoga", "f1-css", "f2", "f3", "f3-none"]
WALL_TIMEOUT = 300
CAPTURED = [("list40", "ltr"), ("list40", "rtl"), ("chat60", "ltr"), ("chat60", "rtl"), ("list785", "ltr"), ("chat1000", "ltr"), ("deep50", "ltr")]


def parse_args():
    p = argparse.ArgumentParser()
    p.add_argument("--target", required=True)
    p.add_argument("--scenarios", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--engine", action="append", default=[], help="name=path of a bench executable")
    p.add_argument("--replay", action="append", default=[], help="name=path of Yoga's replay tool, built with that Yoga")
    p.add_argument("--adb", help="directory on the device that holds the executables and the scenarios")
    p.add_argument("--passes", type=int, default=3)
    p.add_argument("--timeout", type=int, default=900)
    p.add_argument("--hostile-timeout", type=int, default=180)
    p.add_argument("--wrapper", default="", help="command put before each executable, such as qemu-arm")
    p.add_argument("--costs", default="", help="comma-separated microseconds per measure call for the runs with a costly measurer")
    p.add_argument("--trace", action="store_true", help="write every measure call of the first layout of list40 and chat60")
    p.add_argument("--visits", action="append", default=[], help="name of a Yoga engine whose node visits are counted in one layout of deep50, list40 and chat60")
    p.add_argument("--records", help="file of the layout records with their expected frames")
    p.add_argument("--wall", action="append", default=[], help="name of an engine whose solver lays out Kiwi's degenerate wall")
    return p.parse_args()


def record_names(path):
    with open(path) as fh:
        return [line.split()[1] for line in fh if line.startswith("scenario ")]


def pairs(values):
    return [tuple(v.split("=", 1)) for v in values]


class Runner:
    def __init__(self, args):
        self.args = args
        self.results = open(os.path.join(args.out, "results.jsonl"), "a")
        self.frames = os.path.join(args.out, "frames")
        os.makedirs(self.frames, exist_ok=True)

    def record(self, entry):
        entry["target"] = self.args.target
        self.results.write(json.dumps(entry) + "\n")
        self.results.flush()
        print(json.dumps(entry), flush=True)

    def command(self, path, args, timeout):
        if self.args.adb:
            name = os.path.basename(path)
            inner = f"cd {shlex.quote(self.args.adb)} && timeout {timeout} ./{name} " + " ".join(shlex.quote(a) for a in args)
            return ["adb", "shell", inner]
        return shlex.split(self.args.wrapper) + [path] + args

    def execute(self, path, args, timeout):
        started = time.monotonic()
        try:
            done = subprocess.run(self.command(path, args, timeout), capture_output=True, text=True, timeout=timeout + 60 if self.args.adb else timeout)
        except subprocess.TimeoutExpired:
            return None, "", time.monotonic() - started
        elapsed = time.monotonic() - started
        if self.args.adb and done.returncode in (124, 137, 143):
            return None, done.stderr, elapsed
        if done.returncode != 0:
            return done.returncode, done.stderr, elapsed
        return 0, done.stdout, elapsed

    def bench(self, engine, path, scenario, direction, run, frames, extra=(), scenarios=None):
        hostile = scenario in HOSTILE
        timeout = self.args.hostile_timeout if hostile else self.args.timeout
        frames_dir = self.args.adb + "/frames" if self.args.adb else self.frames
        args = [scenarios or self.scenarios_path(), scenario, direction] + ([frames_dir] if frames else []) + list(extra)
        code, output, elapsed = self.execute(path, args, timeout)
        base = {"engine": engine, "scenario": scenario, "dir": direction, "pass": run, "args": " ".join(extra)}
        if code is None:
            self.record({**base, "measure": "timeout", "limit_s": timeout})
            return False
        if code != 0:
            self.record({**base, "measure": "error", "exit": code, "stderr": output[-2000:]})
            return True
        for line in output.splitlines():
            if line.startswith("{"):
                self.record({**json.loads(line), "pass": run, "wall_s": round(elapsed, 3)})
        return True

    def scenarios_path(self):
        return "scenarios.txt" if self.args.adb else self.args.scenarios

    def records(self):
        if not self.args.records:
            return
        path = "records.txt" if self.args.adb else self.args.records
        for name in record_names(self.args.records):
            for direction in ["ltr", "rtl"]:
                for engine, exe in pairs(self.args.engine):
                    if engine in RECORD_ENGINES or engine.startswith("f1-css-"):
                        self.bench(engine, exe, name, direction, "record", True, scenarios=path)

    def walls(self):
        engines = dict(pairs(self.args.engine))
        for engine in self.args.wall:
            code, output, elapsed = self.execute(engines[engine], ["--wall"], WALL_TIMEOUT)
            if code is None:
                self.record({"engine": engine, "scenario": "wall", "measure": "timeout", "limit_s": WALL_TIMEOUT})
                continue
            if code != 0:
                self.record({"engine": engine, "scenario": "wall", "measure": "error", "exit": code, "stderr": (output or "")[-2000:]})
                continue
            for line in output.splitlines():
                if line.startswith("{"):
                    self.record({**json.loads(line), "pass": "wall", "wall_s": round(elapsed, 3)})

    def run(self):
        engines = pairs(self.args.engine)
        timed_out = set()
        if self.args.adb:
            subprocess.run(["adb", "shell", f"mkdir -p {shlex.quote(self.args.adb)}/frames"], check=True)
        self.records()
        self.walls()
        for run in range(1, self.args.passes + 1):
            order = engines[run % len(engines):] + engines[:run % len(engines)]
            for scenario in ROWS + HOSTILE:
                for direction in (["ltr"] if scenario in HOSTILE else ["ltr", "rtl"]):
                    for engine, path in order:
                        if (engine, scenario) in timed_out:
                            self.record({"engine": engine, "scenario": scenario, "dir": direction, "pass": run, "measure": "skipped", "reason": "timed out in an earlier pass"})
                            continue
                        if not self.bench(engine, path, scenario, direction, run, run == 1):
                            timed_out.add((engine, scenario))
        if self.args.adb:
            subprocess.run(["adb", "pull", f"{self.args.adb}/frames", self.args.out], check=True)

    def costly(self):
        costs = [float(c) for c in self.args.costs.split(",") if c]
        memos = [[], ["--memo"], ["--line-memo"]]
        configs = [(0.0, m) for m in memos[1:]] + [(c, m) for c in costs for m in memos]
        for cost, memo in configs:
            extra = ["--cost", f"{cost:g}"] + memo
            for scenario in ROWS:
                for engine, path in pairs(self.args.engine):
                    self.bench(engine, path, scenario, "ltr", "cost", False, extra)

    def traces(self):
        folder = os.path.join(self.args.out, "trace")
        os.makedirs(folder, exist_ok=True)
        for scenario in ["list40", "chat60"]:
            for engine, path in pairs(self.args.engine):
                self.bench(engine, path, scenario, "ltr", "trace", False, ["--trace", os.path.join(folder, f"{engine}.{scenario}.txt")])

    def visits(self):
        engines = dict(pairs(self.args.engine))
        for engine in self.args.visits:
            for scenario in ["deep50", "list40", "chat60"]:
                self.bench(engine, engines[engine], scenario, "ltr", "visits", False, ["--visits"])

    def replay(self):
        for engine, path in pairs(self.args.replay):
            bench = dict(pairs(self.args.engine))[engine]
            captures = os.path.join(self.args.out, "captures", engine)
            os.makedirs(captures, exist_ok=True)
            for scenario, direction in CAPTURED:
                target = os.path.join(captures, f"{scenario}-{direction}.json")
                code, output, _ = self.execute(bench, ["capture", self.args.scenarios, scenario, direction, target], self.args.timeout)
                if code != 0:
                    self.record({"engine": engine, "scenario": scenario, "dir": direction, "measure": "capture-error", "exit": code, "stderr": (output or "")[-2000:]})
            args = [captures] if engine == "yoga-3.2.1" else ["--no-measure-delay", captures]
            code, output, elapsed = self.execute(path, args, 3600)
            if code != 0:
                self.record({"engine": engine, "measure": "replay-error", "exit": code, "stderr": (output or "")[-2000:]})
                continue
            print(output, flush=True)
            for name, what, median in re.findall(r"^(\S+) (tree creation|layout|relayout|total): median: ([0-9.]+) ms", output, re.M):
                scenario, direction = name.rsplit("-", 1)
                self.record({"engine": engine, "scenario": scenario, "dir": direction, "measure": "replay", "part": what, "median_ms": float(median), "wall_s": round(elapsed, 3)})


def main():
    args = parse_args()
    os.makedirs(args.out, exist_ok=True)
    runner = Runner(args)
    runner.run()
    if args.trace:
        runner.traces()
    if args.costs:
        runner.costly()
    if args.visits:
        runner.visits()
    if args.replay:
        runner.replay()


main()
