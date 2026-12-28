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


class Results:
    def __init__(self, model: str = "Google Pixel 8a, akita", os: str = "Android 17, API 37", memory: str = ""):
        self.lines = [
            f"DEVICE\tmodel\t{model}",
            f"DEVICE\tos\t{os}",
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

    def group(self, group: int, operation: str = "row", source: str = "jpeg-sent", condition: str = "big", thermal: int = 0) -> None:
        self.add("GROUP", group, operation, source, condition, self.groups, thermal, "")
        self.groups += 1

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
    ) -> tuple[int, int]:
        start = self.time if start is None else start
        for i, wall in enumerate(walls if index > 0 else []):
            code = excluded[i] if i < len(excluded) else 0
            self.add("SAMPLE", "Pixel 8a", run, group, operation, source, condition, side, index, i, code, wall, wall // 10, wall, wall // 2, 0, 8, "", *output, output[0] * output[1] * 4, start)
            self.samples += 1
            self.excluded += code != 0
        end = start + (duration if duration is not None else sum(walls))
        self.add("BLOCK", group, side, index, start, end, len(walls), *([energy_nj] if energy_nj is not None else []))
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
        launches, idle, problems = experiment.read_results(paths)
        return experiment.analyse(launches, idle, trace, problems, 1, resamples)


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
        master = row(report["sides"], side="master")
        self.assertEqual(master["wall_ns"]["n"], 60)
        self.assertEqual(master["blocks"], 6)
        self.assertEqual(master["cpus"], {"8": 60})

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
        results.end()
        report = analysed(results.text())
        self.assertEqual(report["errors"], [])
        self.assertEqual(row(report["sides"], side="sandbox-new")["wall_ns"]["max"], 10 * MS)
        self.assertEqual([(item["side"], item["code"], item["count"]) for item in report["excluded"]], [("master", 1, 1), ("master", 2, 1), ("sandbox-new", 1, 1), ("sandbox-new", 2, 1)])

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
        for side, peak in (("master", 100 * 1048576), ("sandbox-new", 150 * 1048576)):
            launch = Results(memory=f"row/jpeg-sent/{side}")
            launch.source("jpeg-sent")
            launch.add("MEMORY", "row", "jpeg-sent", side, peak)
            launch.add("END", 0, 0, 0)
            memory.append(launch.text("EXPERIMENT "))
        main = Results()
        main.source("jpeg-sent")
        main.group(0)
        main.sides(0, {"master": [[10 * MS], [10 * MS] * 5], "sandbox-new": [[20 * MS], [20 * MS] * 5]})
        main.end()
        report = analysed("".join(memory) + main.text("EXPERIMENT "))
        self.assertEqual(report["errors"], [])
        self.assertEqual([launch["launch"] for launch in report["launches"]], [1, 2, 3])
        self.assertEqual(list(report["devices"]), ["Google Pixel 8a, akita"])
        self.assertAlmostEqual(row(report["memory"], side="sandbox-new")["over_master"], 1.5)
        self.assertIsNone(row(report["memory"], side="master")["over_master"])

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
        errors = analysed(cut.text(), miscounted.text())["errors"]
        self.assertTrue(any("no END line" in error for error in errors), errors)
        self.assertTrue(any("END counts (3, 0, 0) differ" in error for error in errors), errors)
        self.assertTrue(any("group 1, row/png-sent/big, has no samples" in error for error in errors), errors)
        self.assertTrue(any("aborted: java.lang.IllegalStateException" in error for error in errors), errors)
        self.assertTrue(any("failure:row:jpeg-sent:sandbox-new:big: opened with status 2" in error for error in errors), errors)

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
        results.end()
        errors = analysed(results.text())["errors"]
        self.assertTrue(any("an unreadable SAMPLE line" in error for error in errors), errors)

    def test_groups_started_warm(self):
        results = Results()
        results.group(0, thermal=1)
        results.sides(0, {"master": [[10 * MS], [10 * MS] * 5]})
        results.end()
        notes = analysed(results.text())["notes"]
        self.assertTrue(any("1 of 1 groups started with the thermal status above 0" in note for note in notes), notes)


def rails_trace(blocks: list[tuple[int, int, float]], start: int, end: int, idle_w: float) -> object:
    step = 250 * MS

    def power(time: int) -> float:
        return idle_w + sum(extra for first, last, extra in blocks if first <= time < last)

    big, little, display = [], [], []
    energy_big, energy_little = 0.0, 0.0
    for time in range(start, end + step, step):
        if time > start:
            energy_big += power(time - step) * 0.25 * 1e6
            energy_little += 0.05 * 0.25 * 1e6
        big.append((time, energy_big))
        little.append((time, energy_little))
        display.append((time, time / 1000))
    frequencies = {cpu: experiment.Series.of([(start, 500000.0 + cpu), (end, 500000.0 + cpu)]) for cpu in range(9)}
    return experiment.Trace(
        {"power.rails.cpu.big": experiment.Series.of(big), "power.rails.cpu.little": experiment.Series.of(little), "power.rails.display": experiment.Series.of(display)},
        frequencies,
    )


class EnergyTest(unittest.TestCase):
    def build(self, gap: int) -> tuple[Results, list[tuple[int, int, float]]]:
        results = Results()
        results.time = 100 * SECOND
        extra = {"master": 0.4, "sandbox-new": 0.8}
        powered = []
        for group in range(2):
            results.group(group)
            results.time += gap
            for index in range(6):
                for side in ("master", "sandbox-new") if index % 2 == 0 else ("sandbox-new", "master"):
                    start, end = results.block(group, side, index, [100 * MS] * 30, duration=3 * SECOND)
                    powered.append((start, end, extra[side]))
        results.end()
        return results, powered

    def test_energy_from_rails_less_idle_between_groups(self):
        results, powered = self.build(gap=4 * SECOND)
        trace = rails_trace(powered, 99 * SECOND, results.time + SECOND, idle_w=0.1)
        report = analysed(results.text(), trace=trace)
        self.assertEqual(report["errors"], [])
        self.assertEqual(report["energy"]["rails"], ["power.rails.cpu.big", "power.rails.cpu.little"])
        self.assertEqual(len(report["energy"]["idle"]), 1)
        self.assertAlmostEqual(report["energy"]["idle"][0]["power_mw"], 150, places=6)
        master = row(report["sides"], side="master")["energy"]
        self.assertEqual(master["method"], "rails")
        self.assertEqual(master["blocks"], 10)
        self.assertAlmostEqual(master["net_uj_per_operation"], 0.4 * 3 / 30 * 1e6, places=3)
        self.assertAlmostEqual(master["gross_uj_per_operation"], 0.55 * 3 / 30 * 1e6, places=3)
        self.assertFalse(master["short"])
        frequencies = row(report["sides"], side="master")["frequencies_mhz"]
        self.assertEqual(list(frequencies), ["cpu0-3", "cpu4-7", "cpu8"])
        for name, mhz in {"cpu0-3": 500.0015, "cpu4-7": 500.0055, "cpu8": 500.008}.items():
            self.assertAlmostEqual(frequencies[name], mhz, places=6)
        compared = row(report["comparisons"], side="sandbox-new")
        self.assertAlmostEqual(compared["energy"]["ratio"], 2.0, places=6)
        self.assertAlmostEqual(compared["energy"]["ci"][0], 2.0, places=6)

    def test_session_idle_lines_when_groups_have_no_gaps(self):
        results, powered = self.build(gap=0)
        results.add("IDLE", 90 * SECOND, 98 * SECOND)
        trace = rails_trace(powered, 89 * SECOND, results.time + SECOND, idle_w=0.1)
        report = analysed(results.text(), trace=trace)
        self.assertEqual(len(report["energy"]["idle"]), 1)
        self.assertEqual(report["energy"]["idle"][0]["start_ns"], 90 * SECOND + experiment.IDLE_TRIM_NS)
        self.assertAlmostEqual(row(report["sides"], side="sandbox-new")["energy"]["net_uj_per_operation"], 0.8 * 3 / 30 * 1e6, places=3)

    def test_trace_of_other_clock_is_not_applied(self):
        results, powered = self.build(gap=4 * SECOND)
        trace = rails_trace(powered, 500 * SECOND, 600 * SECOND, idle_w=0.1)
        report = analysed(results.text(), trace=trace)
        self.assertIsNone(row(report["sides"], side="master")["energy"])
        self.assertIn("no launch of an Android device lies within the trace's power rails", report["notes"])

    def test_process_energy_of_blocks(self):
        results = Results(model="iPhone14,7 iPhone", os="iOS 27.0")
        results.group(0)
        for index in range(6):
            results.block(0, "master", index, [10 * MS] * 4, energy_nj=4_000_000)
            results.block(0, "sandbox-new", index, [10 * MS] * 4, energy_nj=6_000_000)
        results.end()
        report = analysed(results.text())
        master = row(report["sides"], side="master")["energy"]
        self.assertEqual(master["method"], "process")
        self.assertAlmostEqual(master["net_uj_per_operation"], 1000)
        self.assertAlmostEqual(row(report["comparisons"], side="sandbox-new")["energy"]["ratio"], 1.5)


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
        self.assertIn("| row | jpeg-sent | big | sandbox-new | 1.50 [1.50, 1.50] | 1.50 [1.50, 1.50] | - | blocks | 6 / 6 |", markdown)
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


if __name__ == "__main__":
    unittest.main()
