#!/usr/bin/env python3

import contextlib
import importlib.util
import io
import json
import math
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("picture_experiment", HERE / "picture-experiment.py")
experiment = importlib.util.module_from_spec(SPEC)
sys.modules["picture_experiment"] = experiment
SPEC.loader.exec_module(experiment)

MS = 1_000_000
SECOND = 1_000_000_000
CAPACITY = "182,182,182,182,725,725,725,725,1024"
BOOTTIME = "CLOCK_BOOTTIME, SystemClock.elapsedRealtimeNanos"
MONOTONIC = "System.nanoTime, CLOCK_MONOTONIC on Linux"


class Results:
    def __init__(self, model: str = "Google Pixel 8a, akita", os: str = "Android 17, API 37", memory: str = "", clock: str = BOOTTIME):
        self.lines = [
            f"DEVICE\tmodel\t{model}",
            f"DEVICE\tos\t{os}",
            f"DEVICE\tclock\t{clock}",
            "DEVICE\toperations\trow",
            f"DEVICE\tcpu_capacity\t{CAPACITY}",
            f"DEVICE\tmemory\t{memory}",
            "DEVICE\texcluded\t1: ran on a CPU outside the condition's mask, 2: the operation failed",
        ]
        self.groups = 0
        self.samples = 0
        self.excluded = 0
        self.time = 100 * SECOND

    def add(self, *fields: object) -> None:
        self.lines.append("\t".join("" if field is None else str(field) for field in fields))

    def source(self, name: str, digest: str = "ab") -> None:
        self.add("SOURCE", name, "jpeg", 4032, 3024, 261000, digest)

    def group(self, group: int, operation: str = "row", source: str = "jpeg-sent", condition: str = "big", thermal: int = 0, headroom: float = None) -> None:
        self.add("GROUP", group, operation, source, condition, self.groups, thermal, "", headroom)
        self.groups += 1

    def idle(self, group: object, duration: int = 3 * SECOND, cpu: int = None) -> None:
        self.add("IDLE", group, self.time, self.time + duration, *([cpu] if cpu is not None else []))
        self.time += duration

    def block(
        self,
        group: int,
        side: str,
        index: int,
        walls: list[int],
        run: int = 1,
        operation: str = "row",
        source: str = "jpeg-sent",
        condition: str = "big",
        excluded: tuple = (),
        output: tuple = (1000, 750),
        start: int = None,
        duration: int = None,
        energy_nj: int = None,
        purpose: str = "timed",
    ) -> tuple[int, int]:
        start = self.time if start is None else start
        for i, wall in enumerate(walls if index > 0 and purpose == "timed" else []):
            code = excluded[i] if i < len(excluded) else 0
            self.add("SAMPLE", "Pixel 8a", run, group, operation, source, condition, side, index, i, code, wall, wall // 10, wall, wall // 2, 0, 8, "", *output, output[0] * output[1] * 4, start)
            self.samples += 1
            self.excluded += code != 0
        end = start + (duration if duration is not None else sum(walls))
        self.add("BLOCK", group, side, index, start, end, len(walls), energy_nj, purpose)
        self.time = end
        return start, end

    def sides(self, group: int, walls: dict[str, list[list[int]]], gap: int = 0, **options: object) -> None:
        self.time += gap
        names = list(walls)
        for index in range(max(len(blocks) for blocks in walls.values())):
            for name in names if index % 2 == 0 else reversed(names):
                if index < len(walls[name]):
                    self.block(group, name, index, walls[name][index], **options)

    def end(self) -> None:
        self.add("END", self.groups, self.samples, self.excluded)

    def text(self, prefix: str = "") -> str:
        return "".join(f"{prefix}{line}\n" for line in self.lines)


def analysed(*texts: str, trace: object = None, resamples: int = 200) -> dict:
    with tempfile.TemporaryDirectory() as directory:
        paths = []
        for i, text in enumerate(texts):
            path = Path(directory) / f"results-{i}.tsv"
            path.write_text(text)
            paths.append(path)
        launches, host, problems = experiment.read_results(paths)
        return experiment.analyse(launches, host, trace, problems, 1, resamples)


def row(rows: list[dict], **match: object) -> dict:
    found = [row for row in rows if all(row[key] == value for key, value in match.items())]
    if len(found) != 1:
        raise AssertionError(f"{len(found)} rows match {match}")
    return found[0]


def warm_and_measured(warm: list[int], measured: list[list[int]]) -> list[list[int]]:
    return [warm] + measured


class StatisticsTest(unittest.TestCase):
    def test_t_quantile_matches_student_t(self):
        exact = {1: 12.7062, 2: 4.3027, 3: 3.1824, 4: 2.7764, 5: 2.5706, 9: 2.2622, 10: 2.2281, 19: 2.0930, 29: 2.0452, 59: 2.0010, 120: 1.9799}
        for df, value in exact.items():
            self.assertAlmostEqual(experiment.t_975(df) / value, 1, delta=2e-3, msg=f"df {df}")

    def test_quantile_interpolates_between_ranks(self):
        values = [float(value) for value in range(1, 11)]
        self.assertAlmostEqual(experiment.quantile(values, 0.9), 9.1)
        self.assertAlmostEqual(experiment.quantile(values, 0.5), 5.5)

    def test_summary(self):
        result = experiment.summary([16, 10, 14, 12])
        sd = math.sqrt(20 / 3)
        self.assertEqual(result["n"], 4)
        self.assertAlmostEqual(result["mean"], 13)
        self.assertAlmostEqual(result["sd"], sd)
        self.assertAlmostEqual(result["ci"][1] - 13, experiment.t_975(3) * sd / 2)
        self.assertAlmostEqual(result["median"], 13)
        self.assertAlmostEqual(result["p90"], 15.4)
        self.assertEqual((result["min"], result["max"]), (10, 16))
        self.assertIsNone(experiment.summary([5])["ci"])
        self.assertIsNone(experiment.summary([]))

    def test_step_mean_and_interpolation(self):
        series = experiment.Series.of([(0, 100.0), (10, 200.0), (10, 300.0), (20, 400.0)])
        self.assertEqual(series.times, [0, 10, 20])
        self.assertAlmostEqual(series.at(5), 200.0)
        self.assertIsNone(series.at(21))
        self.assertAlmostEqual(series.mean(5, 15), (100 * 5 + 300 * 5) / 10)

    def test_clusters_follow_capacities(self):
        clusters = experiment.cpu_clusters({"cpu_capacity": CAPACITY}, list(range(9)))
        self.assertEqual(clusters, [("cpu0-3", [0, 1, 2, 3]), ("cpu4-7", [4, 5, 6, 7]), ("cpu8", [8])])
        self.assertEqual(experiment.cpu_clusters({}, [1, 0]), [("cpu0", [0]), ("cpu1", [1])])


class ComparisonTest(unittest.TestCase):
    def test_ratio_of_means_from_blocks(self):
        results = Results()
        results.source("jpeg-sent")
        results.group(0)
        results.sides(0, {"master": warm_and_measured([10 * MS], [[10 * MS] * 10] * 6), "sandbox-new": warm_and_measured([15 * MS], [[15 * MS] * 10] * 6)})
        results.end()
        report = analysed(results.text())
        self.assertEqual(report["errors"], [])
        compared = row(report["comparisons"], side="sandbox-new")
        self.assertEqual(compared["resampled"], "blocks")
        self.assertEqual(compared["blocks"], [6, 6])
        self.assertAlmostEqual(compared["wall"]["ratio"], 1.5)
        self.assertAlmostEqual(compared["wall"]["ci"][0], 1.5)
        self.assertAlmostEqual(compared["wall"]["ci"][1], 1.5)
        self.assertAlmostEqual(compared["process_cpu"]["ratio"], 1.5)
        self.assertAlmostEqual(compared["caller_worker_cpu"]["ratio"], 1.5)
        self.assertIsNone(compared["process_cpu_less_idle"])
        self.assertTrue(compared["comparable"])
        master = row(report["sides"], side="master")
        self.assertEqual(master["wall_ns"]["n"], 60)
        self.assertEqual(master["blocks"], 6)
        self.assertEqual(master["cpus"], {"8": 60})
        self.assertAlmostEqual(master["caller_worker_cpu_ns"]["mean"], 6 * MS)

    def test_processor_time_less_the_idle_pauses(self):
        results = Results()
        results.idle(0, cpu=300 * MS)
        results.group(0)
        results.sides(0, {"master": [[10 * MS], [10 * MS] * 5], "sandbox-new": [[15 * MS], [15 * MS] * 5]})
        results.end()
        report = analysed(results.text())
        master = row(report["sides"], side="master")
        self.assertAlmostEqual(master["idle_process_cpu_per_s"], 0.1 * SECOND)
        self.assertAlmostEqual(master["process_cpu_less_idle_ns"]["mean"], 9 * MS)
        compared = row(report["comparisons"], side="sandbox-new")
        self.assertAlmostEqual(compared["process_cpu_less_idle"]["ratio"], 1.5)
        self.assertIn("| Process CPU less idle |", experiment.render(report))

    def test_interval_from_resampled_blocks_is_deterministic(self):
        results = Results()
        results.group(0)
        master = [[(10 + block) * MS] * 5 for block in range(8)]
        sandbox = [[(20 + 2 * block) * MS] * 5 for block in range(8)]
        results.sides(0, {"master": [[10 * MS]] + master, "sandbox-reset": [[20 * MS]] + sandbox})
        results.end()
        first, second = analysed(results.text()), analysed(results.text())
        compared = row(first["comparisons"], side="sandbox-reset")
        self.assertAlmostEqual(compared["wall"]["ratio"], 2.0)
        low, high = compared["wall"]["ci"]
        self.assertLess(low, 2.0)
        self.assertGreater(high, 2.0)
        self.assertEqual(compared, row(second["comparisons"], side="sandbox-reset"))

    def test_operations_are_resampled_with_fewer_than_five_blocks(self):
        results = Results()
        results.group(0)
        results.sides(0, {"master": [[10 * MS], [10 * MS, 12 * MS] * 15], "sandbox-reuse": [[11 * MS], [11 * MS, 13 * MS] * 15]})
        results.end()
        compared = row(analysed(results.text())["comparisons"], side="sandbox-reuse")
        self.assertEqual(compared["resampled"], "operations")
        self.assertLess(compared["wall"]["ci"][0], compared["wall"]["ratio"])
        self.assertGreater(compared["wall"]["ci"][1], compared["wall"]["ratio"])

    def test_side_without_master_is_reported_alone(self):
        results = Results(model="Linux runner", os="Linux 6.8 amd64")
        results.group(0, source="webp-1600x1200")
        results.sides(0, {"sandbox-new": [[5 * MS], [5 * MS] * 30]}, source="webp-1600x1200")
        results.end()
        report = analysed(results.text())
        self.assertEqual(report["comparisons"], [])
        self.assertEqual(row(report["sides"], side="sandbox-new")["wall_ns"]["n"], 30)

    def test_excluded_operations_are_counted_and_left_out(self):
        results = Results()
        results.group(0)
        results.sides(0, {"master": [[10 * MS], [10 * MS] * 4], "sandbox-new": [[10 * MS], [10 * MS, 50 * MS, 60 * MS, 10 * MS]]}, excluded=(0, 1, 2, 0))
        results.add("DEVICE", "failure:row:jpeg-sent:sandbox-new:big", "opened with status 2")
        results.add("DEVICE", "failure:row:jpeg-sent:sandbox-reuse:big", "in an energy block: opened with status 5")
        results.end()
        report = analysed(results.text())
        self.assertEqual(report["errors"], [])
        self.assertEqual(row(report["sides"], side="sandbox-new")["wall_ns"]["max"], 10 * MS)
        self.assertEqual([(item["side"], item["code"], item["count"]) for item in report["excluded"]], [("master", 1, 1), ("sandbox-new", 1, 1)])
        failed = [(item["side"], item["failed"], item["attempts"], item["reason"]) for item in report["failed"]]
        self.assertEqual(failed, [("master", 1, 4, None), ("sandbox-new", 1, 4, "opened with status 2"), ("sandbox-reuse", None, None, "in an energy block: opened with status 5")])
        compared = row(report["comparisons"], side="sandbox-new")
        self.assertEqual((compared["failed"], compared["comparable"]), ([1, 1], False))
        markdown = experiment.render(report)
        self.assertIn("| row | jpeg-sent | big | sandbox-new | not comparable | not comparable | not comparable | not comparable | 1 / 1 |", markdown)
        self.assertIn("| 1 | row | jpeg-sent | big | sandbox-new | 1 | 4 | opened with status 2 |", markdown)

    def test_failure_only_in_an_energy_block_is_not_comparable(self):
        results = Results()
        results.group(0)
        results.sides(0, {"master": [[10 * MS], [10 * MS] * 4], "sandbox-new": [[10 * MS], [10 * MS] * 4]})
        results.add("DEVICE", "failure:row:jpeg-sent:sandbox-new:big", "in an energy block: opened with status 5")
        results.end()
        report = analysed(results.text())
        compared = row(report["comparisons"], side="sandbox-new")
        self.assertEqual((compared["failed"], compared["failed_cells"], compared["comparable"]), ([0, 0], ["0+", "0"], False))
        self.assertIn("| not comparable | 0+ / 0 |", experiment.render(report))

    def test_animation_wall_time_is_marked_paced(self):
        results = Results()
        results.group(0, operation="anim", source="gif-480x360")
        results.sides(0, {"master": [[SECOND], [SECOND] * 3], "sandbox-new": [[SECOND], [SECOND] * 3]}, operation="anim", source="gif-480x360")
        results.end()
        report = analysed(results.text())
        compared = row(report["comparisons"], side="sandbox-new")
        self.assertTrue(compared["paced"])
        self.assertIsNone(compared["wall"])
        self.assertAlmostEqual(compared["process_cpu"]["ratio"], 1.0)
        self.assertTrue(row(report["sides"], side="master")["paced"])
        markdown = experiment.render(report)
        self.assertIn("| anim | gif-480x360 | big | sandbox-new | paced | 1.00 [1.00, 1.00] |", markdown)
        self.assertIn("| anim | gif-480x360 | big | master | 3 | 1000 paced |", markdown)
        self.assertIn("Paced: both sides play each frame at its frame time", markdown)

    def test_animation_shown_by_master_as_its_first_frame_is_left_out(self):
        results = Results(model="iPhone14,7 iPhone", os="iOS 27.0", clock="clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)")
        results.add("DEVICE", "master_first_frame_only", "anim/webp-480x360")
        for group, source in ((0, "gif-480x360"), (1, "webp-480x360")):
            results.group(group, operation="anim", source=source)
            results.sides(group, {"master": [[SECOND], [SECOND] * 3], "sandbox-new": [[SECOND], [SECOND] * 3]}, operation="anim", source=source)
        results.end()
        report = analysed(results.text())
        webp = row(report["comparisons"], source="webp-480x360")
        self.assertEqual((webp["first_frame_only"], webp["comparable"]), (True, False))
        self.assertTrue(row(report["comparisons"], source="gif-480x360")["comparable"])
        markdown = experiment.render(report)
        self.assertNotIn("| anim | webp-480x360 | big | sandbox-new | paced |", markdown)
        self.assertIn("| anim | gif-480x360 | big | sandbox-new | paced |", markdown)
        self.assertIn("Left out, as master's side shows only the first frame of the animation: anim/webp-480x360.", markdown)
        self.assertIn("| anim | webp-480x360 | big | master | 3 | 1000 paced first frame |", markdown)

    def test_repeated_group(self):
        results = Results()
        results.group(0)
        results.sides(0, {"master": [[10 * MS], [10 * MS] * 5], "sandbox-new": [[20 * MS], [20 * MS] * 5]})
        results.group(1)
        results.sides(1, {"master": [[11 * MS], [11 * MS] * 5], "sandbox-new": [[24 * MS], [24 * MS] * 5]}, run=2)
        results.end()
        report = analysed(results.text())
        repeat = row(report["repeats"], side="sandbox-new")
        self.assertAlmostEqual(repeat["repeat_over_first"], 1.2)
        self.assertAlmostEqual(repeat["over_master"][0], 2.0)
        self.assertAlmostEqual(repeat["over_master"][1], 24 / 11)
        self.assertEqual(len([item for item in report["comparisons"] if item["run"] == 1]), 1)


class RecordsTest(unittest.TestCase):
    def test_streamed_launches_with_memory(self):
        memory = []
        measured = (("master", 80, 100, 82), ("sandbox-new", 90, 150, 90), ("sandbox-reuse", 90, 130, 95))
        for side, after_reset, peak, after_close in measured:
            launch = Results(memory=f"row/jpeg-sent/{side}")
            launch.source("jpeg-sent")
            launch.add("DEVICE", "memory_reset", 0)
            launch.add("MEMORY", "row", "jpeg-sent", side, peak * 1048576, after_reset * 1048576, after_close * 1048576)
            if side == "sandbox-reuse":
                launch.add("DEVICE", "failure:row:jpeg-sent:sandbox-reuse:background", "chatImageNextFrameBitmap returned -1")
            launch.add("END", 0, 0, 0)
            memory.append(launch.text("EXPERIMENT "))
        main = Results()
        main.source("jpeg-sent")
        main.group(0)
        main.sides(0, {"master": [[10 * MS], [10 * MS] * 5], "sandbox-new": [[20 * MS], [20 * MS] * 5]})
        main.add("DEVICE", "master_send_bitmaps", "HARDWARE")
        main.end()
        report = analysed("".join(memory) + main.text("EXPERIMENT "))
        self.assertEqual(report["errors"], [])
        self.assertEqual([launch["launch"] for launch in report["launches"]], [1, 2, 3, 4])
        self.assertEqual(list(report["devices"]), ["Google Pixel 8a, akita"])
        new = row(report["memory"], side="sandbox-new")
        self.assertEqual((new["peak_bytes"], new["after_reset_bytes"], new["increase_bytes"], new["kept_after_close_bytes"]), (150 * 1048576, 90 * 1048576, 60 * 1048576, 0))
        self.assertAlmostEqual(new["increase_over_master"], 3.0)
        self.assertAlmostEqual(new["kept_over_master"], 0.0)
        master = row(report["memory"], side="master")
        self.assertEqual((master["increase_bytes"], master["kept_after_close_bytes"], master["increase_over_master"], master["kept_over_master"]), (20 * 1048576, 2 * 1048576, None, None))
        reuse = row(report["memory"], side="sandbox-reuse")
        self.assertEqual((reuse["after_close_bytes"], reuse["kept_after_close_bytes"], reuse["failed"]), (95 * 1048576, 5 * 1048576, True))
        self.assertAlmostEqual(reuse["kept_over_master"], 2.5)
        self.assertEqual(
            [(item["run"], item["side"], item["condition"], item["reason"]) for item in report["failed"]], [("memory", "sandbox-reuse", "background", "chatImageNextFrameBitmap returned -1")]
        )
        markdown = experiment.render(report)
        self.assertIn("| row | jpeg-sent | master | 100 | 80.0 | 20.0 | - | 2.00 | - |", markdown)
        self.assertIn("| row | jpeg-sent | sandbox-new | 150 | 90.0 | 60.0 | 3.00 | 0.000 | 0.00 |", markdown)
        self.assertIn("| row | jpeg-sent | sandbox-reuse | 130 | 90.0 | 40.0 failed | 2.00 | 5.00 | 2.50 |", markdown)
        self.assertIn("as master's getBitmapFromUri, here into bitmaps of HARDWARE;\nVmHWM, the peak read here, leaves out the graphics memory of HARDWARE bitmaps.\n", markdown)

    def test_failed_reset_of_the_peak_memory(self):
        launch = Results(memory="row/jpeg-sent/master")
        launch.add("DEVICE", "memory_reset", -1)
        launch.add("MEMORY", "row", "jpeg-sent", "master", 100)
        launch.add("END", 0, 0, 0)
        self.assertTrue(any("the reset of the peak memory returned -1" in error for error in analysed(launch.text())["errors"]))

    def test_checks(self):
        cut = Results()
        cut.group(0)
        cut.sides(0, {"master": [[10 * MS], [10 * MS] * 5]})
        miscounted = Results(model="Other phone")
        miscounted.group(0)
        miscounted.group(1, source="png-sent")
        miscounted.sides(0, {"master": [[10 * MS], [10 * MS] * 5], "sandbox-new": [[10 * MS], [10 * MS] * 5]}, output=(1000, 750))
        miscounted.add("DEVICE", "failure:row:jpeg-sent:sandbox-new:big", "opened with status 2")
        miscounted.add("DEVICE", "aborted", "java.lang.IllegalStateException")
        miscounted.add("END", 3, 0, 0)
        report = analysed(cut.text(), miscounted.text())
        errors = report["errors"]
        self.assertTrue(any("no END line" in error for error in errors), errors)
        self.assertTrue(any("END counts (3, 0, 0) differ" in error for error in errors), errors)
        self.assertTrue(any("group 1, row/png-sent/big, has no samples" in error for error in errors), errors)
        self.assertTrue(any("aborted: java.lang.IllegalStateException" in error for error in errors), errors)
        self.assertFalse(any("failure:" in error for error in errors), errors)
        self.assertEqual([(item["device"], item["side"], item["failed"], item["reason"]) for item in report["failed"]], [("Other phone", "sandbox-new", 0, "opened with status 2")])

    def test_sides_showing_different_sizes(self):
        results = Results()
        results.group(0)
        results.block(0, "master", 1, [10 * MS] * 3, output=(1000, 750))
        results.block(0, "sandbox-new", 1, [10 * MS] * 3, output=(999, 750))
        results.end()
        errors = analysed(results.text())["errors"]
        self.assertTrue(any("show different sizes" in error for error in errors), errors)

    def test_sources_with_different_digests(self):
        first, second = Results(memory="row/jpeg-sent/master"), Results(memory="row/jpeg-sent/sandbox-new")
        first.source("jpeg-sent", "aa")
        second.source("jpeg-sent", "bb")
        first.add("END", 0, 0, 0)
        second.add("END", 0, 0, 0)
        errors = analysed(first.text(), second.text())["errors"]
        self.assertEqual(errors, ["Google Pixel 8a, akita: the source jpeg-sent has different digests: ['aa', 'bb']"])

    def test_unreadable_line(self):
        results = Results()
        results.add("SAMPLE", "short")
        results.add("GROUP", 0, "row", "jpeg-sent", "big", 0, 0, "")
        results.add("BLOCK", 0, "master", 0, SECOND, 2 * SECOND, 1, "", "warm")
        results.end()
        errors = analysed(results.text())["errors"]
        for kind in ("SAMPLE", "GROUP", "BLOCK"):
            self.assertTrue(any(f"an unreadable {kind} line" in error for error in errors), errors)

    def test_groups_started_warm(self):
        results = Results()
        results.group(0, thermal=1)
        results.sides(0, {"master": [[10 * MS], [10 * MS] * 5]})
        results.end()
        notes = analysed(results.text())["notes"]
        self.assertTrue(any("1 of 1 groups started with the thermal status above 0" in note for note in notes), notes)


IDLE_RAILS_W = {
    "power.rails.cpu.little": 0.05,
    "power.rails.ddr.a": 0.2,
    "power.rails.memory.interface": 0.02,
    "power.rails.system.fabric": 0.03,
    "power.rails.gpu": 0.01,
    "power.rails.gpu.l2": 0.004,
}


def rails_trace(blocks: list[tuple[int, int, float, float]], start: int, end: int, idle_w: float, gpu: list[tuple[int, int, float]] = ()) -> object:
    step = 250 * MS

    def power(time: int, rail: str) -> float:
        if rail == "power.rails.cpu.big":
            return idle_w + sum(cpu for first, last, cpu, _ in blocks if first <= time < last)
        if rail == "power.rails.ddr.a":
            return IDLE_RAILS_W[rail] + sum(ddr for first, last, _, ddr in blocks if first <= time < last)
        if rail == "power.rails.gpu":
            return IDLE_RAILS_W[rail] + sum(watts for first, last, watts in gpu if first <= time < last)
        return IDLE_RAILS_W[rail]

    rails = {name: [] for name in ["power.rails.cpu.big", *IDLE_RAILS_W]}
    energy = {name: 0.0 for name in rails}
    for time in range(start, end + step, step):
        for name, points in rails.items():
            if time > start:
                energy[name] += power(time - step, name) * 0.25 * 1e6
            points.append((time, energy[name]))
    frequencies = {cpu: experiment.Series.of([(start, 500000.0 + cpu), (end, 500000.0 + cpu)]) for cpu in range(9)}
    display = experiment.Series.of([(start, 0.0), (end, end / 1000)])
    return experiment.Trace({**{name: experiment.Series.of(points) for name, points in rails.items()}, "power.rails.display": display}, frequencies)


class EnergyTest(unittest.TestCase):
    TIMED_W = {"master": 5.0, "sandbox-new": 7.5}
    ENERGY_W = {"master": (0.4, 0.0), "sandbox-new": (0.8, 0.1)}

    def build(self, operation: str = "row", pauses: bool = True, energy_duration: int = 3 * SECOND) -> tuple[Results, list[tuple[int, int, float, float]]]:
        results = Results()
        results.time = 100 * SECOND
        powered = []
        for group in range(2):
            if pauses:
                results.idle(group)
            results.group(group, operation=operation)
            for index in range(6):
                for side in ("master", "sandbox-new") if index % 2 == 0 else ("sandbox-new", "master"):
                    start, end = results.block(group, side, index, [100 * MS] * 30, operation=operation, duration=3 * SECOND)
                    powered.append((start, end, self.TIMED_W[side], 0.0))
            for index, side in ((6, "master"), (6, "sandbox-new"), (7, "sandbox-new"), (7, "master")) if operation in experiment.SHOWING else ():
                start, end = results.block(group, side, index, [0] * 40, operation=operation, duration=energy_duration, purpose="energy")
                powered.append((start, end, *self.ENERGY_W[side]))
                if side == "master":
                    powered.append((start, start + 200 * MS, 2.0, 0.0))
        results.end()
        return results, powered

    def test_showing_energy_from_energy_blocks_less_idle_before_groups(self):
        results, powered = self.build()
        trace = rails_trace(powered, 99 * SECOND, results.time + SECOND, idle_w=0.1)
        report = analysed(results.text(), trace=trace)
        self.assertEqual(report["errors"], [])
        self.assertEqual(report["energy"]["rails"], ["power.rails.cpu.big", "power.rails.cpu.little"])
        self.assertEqual(report["energy"]["rail_groups"]["ddr"], ["power.rails.ddr.a"])
        self.assertEqual([item["group"] for item in report["energy"]["idle"]], ["0", "1"])
        for item in report["energy"]["idle"]:
            self.assertAlmostEqual(item["power_mw"], 150, places=6)
            self.assertAlmostEqual(item["groups_power_mw"]["ddr"], 200, places=6)
        master = row(report["sides"], side="master")["energy"]
        self.assertEqual((master["method"], master["purpose"], master["blocks"]), ("rails", "energy", 4))
        self.assertAlmostEqual(master["net_uj_per_operation"], 0.4 * 3 / 40 * 1e6, places=3)
        self.assertAlmostEqual(master["gross_uj_per_operation"], 0.55 * 3 / 40 * 1e6, places=3)
        self.assertAlmostEqual(master["operations"], 4 * 40 * 2.5 / 3, places=6)
        self.assertAlmostEqual(master["measured_ns"], 4 * 2.5 * SECOND)
        self.assertFalse(master["short"])
        sandbox = row(report["sides"], side="sandbox-new")["energy"]
        for group, watts in {"cpu": 0.8, "ddr": 0.1, "interface": 0.0, "fabric": 0.0, "gpu": 0.0}.items():
            self.assertAlmostEqual(sandbox["groups_uj_per_operation"][group], watts * 3 / 40 * 1e6, places=3)
        self.assertAlmostEqual(sandbox["sum_uj_per_operation"], 0.9 * 3 / 40 * 1e6, places=3)
        frequencies = row(report["sides"], side="master")["frequencies_mhz"]
        self.assertEqual(list(frequencies), ["cpu0-3", "cpu4-7", "cpu8"])
        for name, mhz in {"cpu0-3": 500.0015, "cpu4-7": 500.0055, "cpu8": 500.008}.items():
            self.assertAlmostEqual(frequencies[name], mhz, places=6)
        compared = row(report["comparisons"], side="sandbox-new")
        self.assertAlmostEqual(compared["energy"]["ratio"], 2.0, places=6)
        self.assertAlmostEqual(compared["energy_sum"]["ratio"], 2.25, places=6)
        self.assertIsNone(compared["energy"]["ci"])
        self.assertAlmostEqual(compared["energy"]["spread"][0], 2.0, places=6)
        self.assertAlmostEqual(compared["energy"]["spread"][1], 2.0, places=6)
        self.assertFalse(compared["energy_short"])
        markdown = experiment.render(report)
        self.assertIn("| Operation | Source | Condition | Side | CPU | DDR | Memory interface | Fabric | GPU | Sum | CPU gross |", markdown)

    def test_gpu_rails_are_a_group_and_in_the_sum(self):
        results, powered = self.build()
        gpu = [(first, last, 0.2) for first, last, cpu, ddr in powered if (cpu, ddr) == self.ENERGY_W["sandbox-new"]]
        trace = rails_trace(powered, 99 * SECOND, results.time + SECOND, idle_w=0.1, gpu=gpu)
        report = analysed(results.text(), trace=trace)
        self.assertEqual(report["energy"]["rail_groups"]["gpu"], ["power.rails.gpu", "power.rails.gpu.l2"])
        for item in report["energy"]["idle"]:
            self.assertAlmostEqual(item["groups_power_mw"]["gpu"], 14, places=6)
        sandbox = row(report["sides"], side="sandbox-new")["energy"]
        self.assertAlmostEqual(sandbox["groups_uj_per_operation"]["gpu"], 0.2 * 3 / 40 * 1e6, places=3)
        self.assertAlmostEqual(sandbox["sum_uj_per_operation"], 1.1 * 3 / 40 * 1e6, places=3)
        self.assertAlmostEqual(row(report["sides"], side="master")["energy"]["groups_uj_per_operation"]["gpu"], 0.0, places=3)
        compared = row(report["comparisons"], side="sandbox-new")
        self.assertAlmostEqual(compared["energy"]["ratio"], 2.0, places=6)
        self.assertAlmostEqual(compared["energy_sum"]["ratio"], 2.75, places=6)
        self.assertIn("GPU power.rails.gpu, power.rails.gpu.l2", experiment.render(report))

    def test_short_energy_blocks_marked_in_the_comparison(self):
        results, powered = self.build(energy_duration=750 * MS)
        trace = rails_trace(powered, 99 * SECOND, results.time + SECOND, idle_w=0.1)
        report = analysed(results.text(), trace=trace)
        master = row(report["sides"], side="master")["energy"]
        self.assertTrue(master["short"])
        self.assertAlmostEqual(master["net_uj_per_operation"], 0.4 * 0.75 / 40 * 1e6, places=3)
        self.assertTrue(row(report["comparisons"], side="sandbox-new")["energy_short"])
        self.assertIn("| 2.00 {2.00, 2.00} short | 2.25 {2.25, 2.25} short | 0 / 0 |", experiment.render(report))

    def test_sending_energy_from_timed_blocks_with_samples(self):
        results, powered = self.build(operation="send")
        trace = rails_trace(powered, 99 * SECOND, results.time + SECOND, idle_w=0.1)
        report = analysed(results.text(), trace=trace)
        master = row(report["sides"], side="master")["energy"]
        self.assertEqual((master["purpose"], master["blocks"]), ("timed", 10))
        self.assertAlmostEqual(master["net_uj_per_operation"], 5.0 * 3 / 30 * 1e6, places=3)
        compared = row(report["comparisons"], side="sandbox-new")
        self.assertAlmostEqual(compared["energy"]["ratio"], 1.5, places=6)
        self.assertAlmostEqual(compared["energy"]["ci"][0], 1.5, places=6)
        self.assertIsNone(compared["energy"]["spread"])

    def test_session_idle_phases_and_not_the_pauses_of_untraced_launches(self):
        results, powered = self.build(pauses=False)
        desktop = Results(model="Linux runner", os="Linux 6.8 amd64", clock=MONOTONIC)
        desktop.time = 110 * SECOND
        desktop.idle(7)
        desktop.end()
        host = f"IDLE\tbefore\t{90 * SECOND}\t{98 * SECOND}\n"
        trace = rails_trace(powered, 89 * SECOND, results.time + SECOND, idle_w=0.1)
        report = analysed(results.text(), desktop.text(), host, trace=trace)
        self.assertEqual([(item["group"], item["start_ns"]) for item in report["energy"]["idle"]], [("before", 90 * SECOND + experiment.IDLE_TRIM_NS)])
        self.assertAlmostEqual(row(report["sides"], side="sandbox-new")["energy"]["net_uj_per_operation"], 0.8 * 3 / 40 * 1e6, places=3)

    def test_trace_of_other_clock_is_not_applied(self):
        results, powered = self.build()
        trace = rails_trace(powered, 500 * SECOND, 600 * SECOND, idle_w=0.1)
        report = analysed(results.text(), trace=trace)
        self.assertIsNone(row(report["sides"], side="master")["energy"])
        self.assertIn("no launch of an Android device lies within the trace's power rails", report["notes"])

    def test_process_energy_of_energy_blocks(self):
        results = Results(model="iPhone14,7 iPhone", os="iOS 27.0", clock="clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)")
        results.group(0)
        for index in range(6):
            results.block(0, "master", index, [10 * MS] * 4, energy_nj=9_000_000)
            results.block(0, "sandbox-new", index, [10 * MS] * 4, energy_nj=9_000_000)
        for index, side, energy_nj in ((6, "master", 4_000_000), (6, "sandbox-new", 6_000_000), (7, "sandbox-new", 6_000_000), (7, "master", 4_000_000)):
            results.block(0, side, index, [0] * 4, energy_nj=energy_nj, purpose="energy")
        results.end()
        report = analysed(results.text())
        master = row(report["sides"], side="master")["energy"]
        self.assertEqual((master["method"], master["purpose"], master["blocks"]), ("process", "energy", 2))
        self.assertAlmostEqual(master["net_uj_per_operation"], 1000)
        self.assertAlmostEqual(row(report["comparisons"], side="sandbox-new")["energy"]["ratio"], 1.5)

    def test_energy_ratio_with_its_spread_over_blocks(self):
        results = Results(model="iPhone14,7 iPhone", os="iOS 27.0", clock="clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)")
        results.group(0)
        for index in range(6):
            results.block(0, "master", index, [10 * MS] * 4)
            results.block(0, "sandbox-new", index, [10 * MS] * 4)
        for index, side, energy_nj in ((6, "master", 4_000_000), (6, "sandbox-new", 6_000_000), (7, "sandbox-new", 9_000_000), (7, "master", 5_000_000)):
            results.block(0, side, index, [0] * 4, energy_nj=energy_nj, purpose="energy")
        results.end()
        report = analysed(results.text())
        energy = row(report["comparisons"], side="sandbox-new")["energy"]
        self.assertAlmostEqual(energy["ratio"], 15 / 9)
        self.assertIsNone(energy["ci"])
        self.assertAlmostEqual(energy["spread"][0], 1.2)
        self.assertAlmostEqual(energy["spread"][1], 2.25)
        self.assertIn("| 1.67 {1.20, 2.25} | 0 / 0 |", experiment.render(report))


class HostTest(unittest.TestCase):
    def test_groups_with_headroom_and_temperatures(self):
        results = Results()
        results.time = 100 * SECOND
        for group, headroom in ((0, 0.42), (1, 0.45), (2, None)):
            results.idle(group)
            results.group(group, headroom=headroom)
            results.sides(group, {"master": [[SECOND], [9 * SECOND]]})
        results.end()
        samples = ((100, 40.0), (110, 40.4), (120, 41.0), (130, 42.0))
        host = "".join(
            f"TEMPERATURE\t{time * SECOND}\t{name}\t{kind}\t{value}\n" for time, big in samples for name, kind, value in (("BIG", 0, big), ("LITTLE", 0, 35.0), ("VIRTUAL-SKIN", 3, 60.0))
        )
        report = analysed(results.text(), host)
        groups = report["groups"]
        self.assertEqual([item["headroom"] for item in groups], [0.42, 0.45, None])
        for item, cpu in zip(groups, (40.12, 40.76, 41.9)):
            self.assertAlmostEqual(item["cpu_c"], cpu, places=6)
            self.assertAlmostEqual(item["cpu_rise_c"], cpu - 40.12, places=6)
        self.assertTrue(any("1 of 3 groups started more than 1 °C above" in note for note in report["notes"]), report["notes"])
        self.assertIn("| 1 | 1 | row | jpeg-sent | big | 0 | 0.450 | 40.8 | 0.6 |", experiment.render(report))

    def test_screen_asleep_during_groups(self):
        results = Results()
        results.time = 100 * SECOND
        results.group(0)
        results.sides(0, {"master": [[SECOND], [9 * SECOND]]})
        results.end()
        host = "".join(f"WAKEFULNESS\t{time * SECOND}\t{state}\n" for time, state in ((105, "Asleep"), (108, "Awake"), (200, "Asleep")))
        self.assertEqual(analysed(results.text(), host)["errors"], ["the screen was Asleep at 1 of 2 host samples during groups"])


class OutputTest(unittest.TestCase):
    def results(self) -> Results:
        results = Results()
        results.source("jpeg-sent")
        results.group(0)
        results.sides(0, {"master": warm_and_measured([10 * MS], [[10 * MS] * 10] * 6), "sandbox-new": warm_and_measured([15 * MS], [[15 * MS] * 10] * 6)})
        results.end()
        return results

    def test_markdown_and_json(self):
        report = analysed(self.results().text())
        markdown = experiment.render(report)
        self.assertIn("### Sandbox over master", markdown)
        self.assertIn("| row | jpeg-sent | big | sandbox-new | 1.50 [1.50, 1.50] | 1.50 [1.50, 1.50] | 1.50 [1.50, 1.50] | - | 0 / 0 | blocks | 6 / 6 |", markdown)
        self.assertIn("| row | jpeg-sent | big | master | 60 | 10.0 | 0.000 | [10.0, 10.0] | 0.0% | 10.0 | 10.0 | 10.0 | 10.0 |", markdown)
        self.assertIn("Every launch ended with END", markdown)
        self.assertEqual(json.loads(json.dumps(report))["comparisons"][0]["side"], "sandbox-new")

    def test_main_writes_files_and_fails_strictly(self):
        with tempfile.TemporaryDirectory() as directory:
            good, cut = Path(directory) / "good.tsv", Path(directory) / "cut.tsv"
            good.write_text(self.results().text())
            cut.write_text(self.results().text().replace("END\t", "NOT\t"))
            markdown, report = Path(directory) / "analysis.md", Path(directory) / "analysis.json"
            self.assertEqual(experiment.main([str(good), "--strict", "--markdown", str(markdown), "--json", str(report), "--resamples", "50"]), 0)
            self.assertIn("## Google Pixel 8a, akita", markdown.read_text())
            self.assertEqual(json.loads(report.read_text())["errors"], [])
            with contextlib.redirect_stdout(io.StringIO()) as output:
                self.assertEqual(experiment.main([str(cut), "--strict", "--resamples", "50"]), 1)
            self.assertIn("no END line", output.getvalue())

    def test_failed_operations_fail_strictly_unless_allowed(self):
        results = Results()
        results.group(0)
        results.sides(0, {"master": [[10 * MS], [10 * MS] * 5]})
        results.add("DEVICE", "failure:row:jpeg-sent:master:big", "opened with status 2")
        results.end()
        with tempfile.TemporaryDirectory() as directory:
            failed = Path(directory) / "failed.tsv"
            failed.write_text(results.text())
            with contextlib.redirect_stdout(io.StringIO()) as output:
                self.assertEqual(experiment.main([str(failed), "--strict", "--resamples", "50"]), 1)
                self.assertEqual(experiment.main([str(failed), "--strict", "--allow-failures", "--resamples", "50"]), 0)
            self.assertIn("- failure: ", output.getvalue())


if __name__ == "__main__":
    unittest.main()
