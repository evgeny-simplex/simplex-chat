#!/usr/bin/env python3

import argparse
import json
import math
import random
import statistics
import sys
from bisect import bisect_right
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Optional

OPERATIONS = ["send", "row", "full", "preview", "anim"]
CONDITIONS = ["main", "background", "little", "big"]
SIDES = ["master", "sandbox-new", "sandbox-reset", "sandbox-reuse"]
SHOWING = {"row", "full", "preview", "anim"}
PACED = {"anim"}
RECORDS = {"DEVICE", "SOURCE", "GROUP", "BLOCK", "SAMPLE", "MEMORY", "END", "IDLE", "TEMPERATURE", "WAKEFULNESS"}
HOST_RECORDS = {"TEMPERATURE", "WAKEFULNESS"}
PURPOSES = {"timed", "energy"}
STREAM_PREFIX = "EXPERIMENT "
PRECISION = 0.05
MIN_BLOCKS = 5
IDLE_TRIM_NS = 500_000_000
IDLE_MIN_NS = 1_000_000_000
BLOCK_TRIM_NS = 250_000_000
ENERGY_MIN_NS = 2_000_000_000
RAIL_GROUPS = {"cpu": "power.rails.cpu.", "ddr": "power.rails.ddr.", "interface": "power.rails.memory.interface", "fabric": "power.rails.system.fabric", "gpu": "power.rails.gpu"}
RAIL_NAMES = {"cpu": "CPU", "ddr": "DDR", "interface": "Memory interface", "fabric": "Fabric", "gpu": "GPU", "process": "Process"}
FAILED = 2
CPU_TEMPERATURE = 0
RISE_LIMIT_C = 1.0
AWAKE = "Awake"
Z_975 = 1.959963984540054

SideKey = tuple[str, int, str, str, str, str]
BlockId = tuple[str, int, str, int]
Units = list[tuple[float, float]]
Interval = tuple[str, int, int, Optional[int]]


def optional_int(text: str) -> Optional[int]:
    return int(text) if text.strip() else None


def optional_float(text: str) -> Optional[float]:
    return float(text) if text.strip() else None


def failure_key(operation: str, source: str, side: str, condition: str) -> str:
    return f"failure:{operation}:{source}:{side}:{condition}"


@dataclass
class Group:
    id: str
    operation: str
    source: str
    condition: str
    order: int
    thermal: str
    headroom: Optional[float]


@dataclass
class Block:
    group: str
    start: int
    end: int
    operations: int
    energy_nj: Optional[int]
    purpose: str


@dataclass
class Sample:
    device: str
    run: int
    group: str
    operation: str
    source: str
    condition: str
    side: str
    block: int
    excluded: int
    wall: int
    thread_cpu: Optional[int]
    process_cpu: Optional[int]
    worker_cpu: Optional[int]
    instance: Optional[int]
    cpu: Optional[int]
    output: tuple[Optional[int], Optional[int], Optional[int]]


@dataclass
class Launch:
    file: str
    number: int
    device: dict[str, str] = field(default_factory=dict)
    sources: list[tuple[str, str, str, str, str, str]] = field(default_factory=list)
    groups: dict[str, Group] = field(default_factory=dict)
    blocks: dict[tuple[str, str, int], Block] = field(default_factory=dict)
    samples: list[Sample] = field(default_factory=list)
    memory: list[tuple[str, str, str, int, Optional[int], Optional[int]]] = field(default_factory=list)
    idle: list[Interval] = field(default_factory=list)
    end: Optional[tuple[int, int, int]] = None
    label: str = ""

    @property
    def name(self) -> str:
        return f"{self.file}, launch {self.number} ({self.device.get('memory') or self.device.get('operations', '?')})"

    @property
    def on_boottime(self) -> bool:
        return self.device.get("clock", "").startswith("CLOCK_BOOTTIME")

    @property
    def idle_cpu_rate(self) -> Optional[float]:
        measured = [(end - start, cpu) for _, start, end, cpu in self.idle if cpu is not None and end > start]
        duration = sum(span for span, _ in measured)
        return sum(cpu for _, cpu in measured) / duration if duration else None


@dataclass
class Host:
    idle: list[Interval] = field(default_factory=list)
    temperatures: list[tuple[int, str, int, float]] = field(default_factory=list)
    wakefulness: list[tuple[int, str]] = field(default_factory=list)


@dataclass
class Series:
    times: list[int]
    values: list[float]

    @staticmethod
    def of(points: list[tuple[int, float]]) -> "Series":
        times: list[int] = []
        values: list[float] = []
        for time, value in sorted(points):
            if times and times[-1] == time:
                values[-1] = value
            else:
                times.append(time)
                values.append(value)
        return Series(times, values)

    def at(self, time: int) -> Optional[float]:
        if not self.times or time < self.times[0] or time > self.times[-1]:
            return None
        i = bisect_right(self.times, time)
        if i == len(self.times):
            return self.values[-1]
        before, after = self.times[i - 1], self.times[i]
        return self.values[i - 1] + (self.values[i] - self.values[i - 1]) * (time - before) / (after - before)

    def mean(self, start: int, end: int) -> Optional[float]:
        if not self.times or end <= max(start, self.times[0]):
            return None
        first = max(start, self.times[0])
        time = first
        i = bisect_right(self.times, time) - 1
        total = 0.0
        while time < end:
            until = min(self.times[i + 1] if i + 1 < len(self.times) else end, end)
            total += self.values[i] * (until - time)
            time = until
            i += 1
        return total / (end - first)


@dataclass
class Trace:
    rails: dict[str, Series]
    frequencies: dict[int, Series]

    def group_rails(self, group: str) -> list[str]:
        return sorted(name for name in self.rails if name.startswith(RAIL_GROUPS[group]))

    @property
    def cpu_rails(self) -> list[str]:
        return self.group_rails("cpu")

    @property
    def groups(self) -> list[str]:
        return [group for group in RAIL_GROUPS if self.group_rails(group)]

    def energy(self, start: int, end: int, group: str = "cpu") -> Optional[float]:
        names = self.group_rails(group)
        if not names:
            return None
        total = 0.0
        for name in names:
            before, after = self.rails[name].at(start), self.rails[name].at(end)
            if before is None or after is None:
                return None
            total += after - before
        return total

    def energies(self, start: int, end: int) -> Optional[dict[str, float]]:
        found = {group: self.energy(start, end, group) for group in self.groups}
        return {group: energy for group, energy in found.items() if energy is not None} if found.get("cpu") is not None else None

    def covers(self, launch: Launch) -> bool:
        names = self.cpu_rails
        if not launch.blocks or not names or not launch.on_boottime:
            return False
        first = max(self.rails[name].times[0] for name in names)
        last = min(self.rails[name].times[-1] for name in names)
        return all(first <= block.start and block.end <= last for block in launch.blocks.values())


@dataclass
class Idle:
    group: str
    start: int
    end: int
    power: dict[str, float]


@dataclass
class Side:
    key: SideKey
    device: dict[str, str]
    samples: list[Sample] = field(default_factory=list)
    blocks: dict[BlockId, Block] = field(default_factory=dict)
    units: dict[BlockId, list[Sample]] = field(default_factory=dict)
    energy_only: list[Block] = field(default_factory=list)
    idle_cpu_rate: Optional[float] = None

    @property
    def included(self) -> list[Sample]:
        return [sample for sample in self.samples if sample.excluded == 0]

    @property
    def failed(self) -> int:
        return sum(1 for sample in self.samples if sample.excluded == FAILED)

    @property
    def failure_reason(self) -> Optional[str]:
        return self.device.get(failure_key(self.key[2], self.key[3], self.key[5], self.key[4]))

    @property
    def failed_cell(self) -> str:
        return f"{self.failed}+" if self.failed == 0 and self.failure_reason is not None else str(self.failed)

    @property
    def first_frame_only(self) -> bool:
        return self.key[5] == "master" and f"{self.key[2]}/{self.key[3]}" in self.device.get("master_first_frame_only", "").split(",")

    @property
    def measured(self) -> list[Block]:
        return [block for identity, block in self.blocks.items() if identity in self.units and block.operations > 0]

    @property
    def energy_blocks(self) -> list[Block]:
        return self.energy_only if self.key[2] in SHOWING else self.measured


def read_results(paths: list[Path]) -> tuple[list[Launch], Host, list[str]]:
    launches: list[Launch] = []
    host = Host()
    problems: list[str] = []
    for path in paths:
        launch: Optional[Launch] = None
        with open(path, encoding="utf-8", errors="replace") as lines:
            for number, raw in enumerate(lines, 1):
                fields = raw.rstrip("\r\n").removeprefix(STREAM_PREFIX).split("\t")
                kind = fields[0]
                if kind not in RECORDS:
                    continue
                try:
                    open_launch = launch is not None and launch.end is None
                    if kind in HOST_RECORDS or (kind == "IDLE" and not open_launch):
                        read_host(host, kind, fields)
                        continue
                    if not open_launch:
                        launch = Launch(str(path), sum(1 for other in launches if other.file == str(path)) + 1)
                        launches.append(launch)
                    read_record(launch, kind, fields)
                except (IndexError, ValueError) as error:
                    problems.append(f"{path}:{number}: an unreadable {kind} line: {error}")
    for launch in launches:
        launch.label = launch.device.get("model") or (launch.samples[0].device if launch.samples else Path(launch.file).name)
    return launches, host, problems


def read_interval(fields: list[str]) -> Interval:
    return (fields[1], int(fields[2]), int(fields[3]), optional_int(fields[4]) if len(fields) > 4 else None)


def read_host(host: Host, kind: str, fields: list[str]) -> None:
    if kind == "IDLE":
        host.idle.append(read_interval(fields))
    elif kind == "TEMPERATURE":
        host.temperatures.append((int(fields[1]), fields[2], int(fields[3]), float(fields[4])))
    elif kind == "WAKEFULNESS":
        host.wakefulness.append((int(fields[1]), fields[2]))


def read_record(launch: Launch, kind: str, fields: list[str]) -> None:
    if kind == "DEVICE":
        launch.device[fields[1]] = fields[2] if len(fields) > 2 else ""
    elif kind == "SOURCE":
        launch.sources.append((fields[1], fields[2], fields[3], fields[4], fields[5], fields[6]))
    elif kind == "GROUP":
        launch.groups[fields[1]] = Group(fields[1], fields[2], fields[3], fields[4], int(fields[5]), fields[6], optional_float(fields[8]))
    elif kind == "BLOCK":
        if fields[8] not in PURPOSES:
            raise ValueError(f"the purpose {fields[8]!r}, not one of {sorted(PURPOSES)}")
        launch.blocks[(fields[1], fields[2], int(fields[3]))] = Block(fields[1], int(fields[4]), int(fields[5]), int(fields[6]), optional_int(fields[7]), fields[8])
    elif kind == "IDLE":
        launch.idle.append(read_interval(fields))
    elif kind == "SAMPLE":
        if len(fields) < 22:
            raise ValueError(f"{len(fields) - 1} fields, not 21")
        launch.samples.append(
            Sample(
                device=fields[1],
                run=int(fields[2]),
                group=fields[3],
                operation=fields[4],
                source=fields[5],
                condition=fields[6],
                side=fields[7],
                block=int(fields[8]),
                excluded=int(fields[10]),
                wall=int(fields[11]),
                thread_cpu=optional_int(fields[12]),
                process_cpu=optional_int(fields[13]),
                worker_cpu=optional_int(fields[14]),
                instance=optional_int(fields[15]),
                cpu=optional_int(fields[16]),
                output=(optional_int(fields[18]), optional_int(fields[19]), optional_int(fields[20])),
            )
        )
    elif kind == "MEMORY":
        extra = [optional_int(fields[i]) if len(fields) > i else None for i in (5, 6)]
        launch.memory.append((fields[1], fields[2], fields[3], int(fields[4]), extra[0], extra[1]))
    elif kind == "END":
        launch.end = (int(fields[1]), int(fields[2]), int(fields[3]))


def read_trace(path: Path) -> Trace:
    try:
        from perfetto.trace_processor import TraceProcessor
    except ImportError:
        sys.exit("--trace needs the Python package perfetto: pip install perfetto")

    processor = TraceProcessor(trace=str(path))
    try:
        rails: dict[str, list[tuple[int, float]]] = defaultdict(list)
        for row in processor.query(
            "select t.name as name, c.ts as ts, c.value as value from counter c join counter_track t on c.track_id = t.id "
            "where t.name glob 'power.*' order by t.name, c.ts"
        ):
            rails[row.name].append((int(row.ts), float(row.value)))
        frequencies: dict[int, list[tuple[int, float]]] = defaultdict(list)
        for row in processor.query(
            "select t.cpu as cpu, c.ts as ts, c.value as value from counter c join cpu_counter_track t on c.track_id = t.id "
            "where t.name = 'cpufreq' order by t.cpu, c.ts"
        ):
            frequencies[int(row.cpu)].append((int(row.ts), float(row.value)))
    finally:
        processor.close()
    return Trace({name: Series.of(points) for name, points in rails.items()}, {cpu: Series.of(points) for cpu, points in frequencies.items()})


def t_975(df: int) -> float:
    if df == 1:
        return 12.706204736174698
    if df == 2:
        return 4.302652729749464
    z = Z_975
    terms = [
        (z**3 + z) / 4,
        (5 * z**5 + 16 * z**3 + 3 * z) / 96,
        (3 * z**7 + 19 * z**5 + 17 * z**3 - 15 * z) / 384,
        (79 * z**9 + 776 * z**7 + 1482 * z**5 - 1920 * z**3 - 945 * z) / 92160,
    ]
    return z + sum(term / df ** (power + 1) for power, term in enumerate(terms))


def quantile(ordered: list[float], q: float) -> float:
    position = (len(ordered) - 1) * q
    below = math.floor(position)
    above = min(below + 1, len(ordered) - 1)
    return ordered[below] + (position - below) * (ordered[above] - ordered[below])


def summary(values: list[float]) -> Optional[dict]:
    if not values:
        return None
    ordered = sorted(values)
    mean = statistics.fmean(ordered)
    sd = statistics.stdev(ordered) if len(ordered) > 1 else None
    half = t_975(len(ordered) - 1) * sd / math.sqrt(len(ordered)) if sd is not None else None
    return {
        "n": len(ordered),
        "mean": mean,
        "sd": sd,
        "ci": [mean - half, mean + half] if half is not None else None,
        "half_width_fraction": half / mean if half is not None and mean else None,
        "median": statistics.median(ordered),
        "p90": quantile(ordered, 0.9),
        "min": ordered[0],
        "max": ordered[-1],
    }


def mean_of(units: Units) -> Optional[float]:
    total, count = sum(unit[0] for unit in units), sum(unit[1] for unit in units)
    return total / count if count else None


def resampled_ratio(side: Units, master: Units, seed: str, resamples: int) -> Optional[list[float]]:
    rng = random.Random(seed)
    ratios = []
    for _ in range(resamples):
        numerator = mean_of(rng.choices(side, k=len(side)))
        denominator = mean_of(rng.choices(master, k=len(master)))
        if numerator is not None and denominator:
            ratios.append(numerator / denominator)
    if not ratios:
        return None
    ratios.sort()
    return [quantile(ratios, 0.025), quantile(ratios, 0.975)]


def block_spread(side: Units, master: Units) -> Optional[list[float]]:
    sides = [energy / operations for energy, operations in side if operations]
    masters = [energy / operations for energy, operations in master if operations]
    if not sides or not masters or min(masters) <= 0:
        return None
    return [min(sides) / max(masters), max(sides) / min(masters)]


def index_in(values: list[str], value: str) -> int:
    return values.index(value) if value in values else len(values)


def collect_sides(launches: list[Launch]) -> dict[SideKey, Side]:
    sides: dict[SideKey, Side] = {}
    for launch in launches:
        for sample in launch.samples:
            key = (launch.label, sample.run, sample.operation, sample.source, sample.condition, sample.side)
            side = sides.setdefault(key, Side(key, launch.device, idle_cpu_rate=launch.idle_cpu_rate))
            side.samples.append(sample)
            identity = (launch.file, launch.number, sample.group, sample.block)
            block = launch.blocks.get((sample.group, sample.side, sample.block))
            if block is not None:
                side.blocks[identity] = block
            if sample.excluded == 0:
                side.units.setdefault(identity, []).append(sample)
        runs = {sample.group: sample.run for sample in launch.samples}
        for (group_id, name, _), block in launch.blocks.items():
            group = launch.groups.get(group_id)
            if block.purpose == "energy" and group is not None and group_id in runs:
                side = sides.get((launch.label, runs[group_id], group.operation, group.source, group.condition, name))
                if side is not None:
                    side.energy_only.append(block)
    return sides


Metric = Callable[[Side, Sample], Optional[float]]


def wall(side: Side, sample: Sample) -> Optional[float]:
    return sample.wall


def process_cpu(side: Side, sample: Sample) -> Optional[float]:
    return sample.process_cpu


def caller_worker_cpu(side: Side, sample: Sample) -> Optional[float]:
    return sample.thread_cpu + sample.worker_cpu if sample.thread_cpu is not None and sample.worker_cpu is not None else None


def process_cpu_less_idle(side: Side, sample: Sample) -> Optional[float]:
    return sample.process_cpu - side.idle_cpu_rate * sample.wall if sample.process_cpu is not None and side.idle_cpu_rate is not None else None


def sample_units(side: Side, by_block: bool, metric: Metric) -> Units:
    groups = side.units.values() if by_block else [[sample] for sample in side.included]
    known = [[value for value in (metric(side, sample) for sample in samples) if value is not None] for samples in groups]
    return [(sum(values), len(values)) for values in known if values]


def metric_summary(side: Side, metric: Metric) -> Optional[dict]:
    return summary([value for value in (metric(side, sample) for sample in side.included) if value is not None])


def cpu_clusters(device: dict[str, str], cpus: list[int]) -> list[tuple[str, list[int]]]:
    capacities = [int(value) for value in device.get("cpu_capacity", "").split(",") if value.strip()]
    if len(capacities) < max(cpus, default=-1) + 1:
        return [(f"cpu{cpu}", [cpu]) for cpu in sorted(cpus)]
    clusters: dict[int, list[int]] = defaultdict(list)
    for cpu, capacity in enumerate(capacities):
        clusters[capacity].append(cpu)
    return [(cluster_name(members), members) for _, members in sorted(clusters.items())]


def cluster_name(cpus: list[int]) -> str:
    if len(cpus) > 1 and cpus == list(range(cpus[0], cpus[-1] + 1)):
        return f"cpu{cpus[0]}-{cpus[-1]}"
    return "cpu" + ",".join(str(cpu) for cpu in cpus)


@dataclass
class BlockEnergy:
    method: str
    purpose: str
    start: int
    end: int
    operations: float
    gross: dict[str, float]
    net: dict[str, float]

    @property
    def primary(self) -> str:
        return "process" if self.method == "process" else "cpu"


@dataclass
class Energy:
    trace: Optional[Trace]
    idle: list[Idle]

    def block(self, block: Block) -> Optional[BlockEnergy]:
        if block.energy_nj is not None:
            energy = {"process": block.energy_nj / 1000}
            return BlockEnergy("process", block.purpose, block.start, block.end, block.operations, energy, energy)
        start, end = block.start + BLOCK_TRIM_NS, block.end - BLOCK_TRIM_NS
        if self.trace is None or not self.idle or end <= start:
            return None
        gross = self.trace.energies(start, end)
        if gross is None:
            return None
        middle = (start + end) / 2
        nearest = min(self.idle, key=lambda idle: abs((idle.start + idle.end) / 2 - middle))
        net = {group: energy - nearest.power[group] * (end - start) for group, energy in gross.items() if group in nearest.power}
        return BlockEnergy("rails", block.purpose, start, end, block.operations * (end - start) / (block.end - block.start), gross, net)

    def known(self, side: Side) -> list[BlockEnergy]:
        return [energy for energy in map(self.block, side.energy_blocks) if energy is not None]

    def units(self, side: Side, group: Optional[str] = None) -> Units:
        known = self.known(side)
        return [(energy.net[group or energy.primary], energy.operations) for energy in known if (group or energy.primary) in energy.net]

    def sum_units(self, side: Side) -> Units:
        return [(sum(energy.net.values()), energy.operations) for energy in self.known(side) if energy.method == "rails"]

    def side(self, side: Side) -> Optional[dict]:
        known = self.known(side)
        if not known:
            return None
        primary = known[0].primary
        operations = sum(energy.operations for energy in known)
        duration = sum(energy.end - energy.start for energy in known)
        per_block = [energy.net[primary] / energy.operations for energy in known]
        groups = [group for group in RAIL_GROUPS if any(group in energy.net for energy in known)]
        rails = known[0].method == "rails"
        return {
            "method": known[0].method,
            "purpose": known[0].purpose,
            "net_uj_per_operation": mean_of(self.units(side)),
            "gross_uj_per_operation": sum(energy.gross[primary] for energy in known) / operations,
            "groups_uj_per_operation": {group: mean_of(self.units(side, group)) for group in groups} if rails else None,
            "sum_uj_per_operation": mean_of(self.sum_units(side)) if rails else None,
            "sd_uj_over_blocks": statistics.stdev(per_block) if len(per_block) > 1 else None,
            "blocks": len(known),
            "blocks_without_energy": len(side.energy_blocks) - len(known),
            "operations": operations,
            "measured_ns": duration,
            "short": rails and duration < ENERGY_MIN_NS,
        }

    def frequencies(self, side: Side) -> Optional[dict[str, float]]:
        if self.trace is None or not self.trace.frequencies:
            return None
        result = {}
        for name, cpus in cpu_clusters(side.device, list(self.trace.frequencies)):
            weighted, duration = 0.0, 0
            for cpu in cpus:
                series = self.trace.frequencies.get(cpu)
                for block in side.energy_blocks:
                    mean = series.mean(block.start, block.end) if series is not None else None
                    if mean is not None:
                        weighted += mean * (block.end - block.start)
                        duration += block.end - block.start
            if duration:
                result[name] = weighted / duration / 1000
        return result or None


def group_spans(launch: Launch) -> dict[str, tuple[int, int]]:
    spans: dict[str, tuple[int, int]] = {}
    for block in launch.blocks.values():
        span = spans.get(block.group)
        spans[block.group] = (min(span[0], block.start), max(span[1], block.end)) if span else (block.start, block.end)
    return spans


def idle_baseline(trace: Trace, intervals: list[Interval]) -> list[Idle]:
    result = []
    for group, start, end, _ in intervals:
        trimmed_start, trimmed_end = start + IDLE_TRIM_NS, end - IDLE_TRIM_NS
        if trimmed_end - trimmed_start < IDLE_MIN_NS:
            continue
        energies = trace.energies(trimmed_start, trimmed_end)
        if energies is not None:
            result.append(Idle(group, trimmed_start, trimmed_end, {rails: energy / (trimmed_end - trimmed_start) for rails, energy in energies.items()}))
    return result


def hottest_cpu(host: Host) -> Series:
    hottest: dict[int, float] = {}
    for time, _, kind, value in host.temperatures:
        if kind == CPU_TEMPERATURE:
            hottest[time] = max(value, hottest.get(time, value))
    return Series.of(list(hottest.items()))


def group_rows(launch: Launch, hottest: Series) -> list[dict]:
    spans = group_spans(launch)
    started = hottest.at(min(start for start, _ in spans.values())) if spans and launch.on_boottime else None
    rows = []
    for group in sorted(launch.groups.values(), key=lambda group: group.order):
        cpu = hottest.at(spans[group.id][0]) if group.id in spans and launch.on_boottime else None
        rows.append(
            {
                "device": launch.label,
                "launch": f"{launch.file}#{launch.number}",
                "order": group.order,
                "group": group.id,
                "operation": group.operation,
                "source": group.source,
                "condition": group.condition,
                "thermal_status": group.thermal,
                "headroom": group.headroom,
                "cpu_c": cpu,
                "cpu_rise_c": cpu - started if cpu is not None and started is not None else None,
            }
        )
    return rows


def screen_errors(launches: list[Launch], host: Host) -> list[str]:
    spans = [span for launch in launches if launch.on_boottime for span in group_spans(launch).values()]
    during = [state for time, state in host.wakefulness if any(start <= time <= end for start, end in spans)]
    asleep = [state for state in during if state != AWAKE]
    return [f"the screen was {', '.join(sorted(set(asleep)))} at {len(asleep)} of {len(during)} host samples during groups"] if asleep else []


def side_report(side: Side, energy: Energy) -> dict:
    label, run, operation, source, condition, name = side.key
    included = side.included
    cpus: dict[str, int] = defaultdict(int)
    for sample in included:
        cpus["?" if sample.cpu is None else str(sample.cpu)] += 1
    return {
        "device": label,
        "run": run,
        "operation": operation,
        "source": source,
        "condition": condition,
        "side": name,
        "samples": len(side.samples),
        "excluded": len(side.samples) - len(included),
        "failed": side.failed,
        "blocks": len(side.units),
        "paced": operation in PACED,
        "first_frame_only": side.first_frame_only,
        "wall_ns": summary([sample.wall for sample in included]),
        "process_cpu_ns": summary([sample.process_cpu for sample in included if sample.process_cpu is not None]),
        "thread_cpu_ns": summary([sample.thread_cpu for sample in included if sample.thread_cpu is not None]),
        "worker_cpu_ns": summary([sample.worker_cpu for sample in included if sample.worker_cpu is not None]),
        "caller_worker_cpu_ns": metric_summary(side, caller_worker_cpu),
        "idle_process_cpu_per_s": side.idle_cpu_rate * 1e9 if side.idle_cpu_rate is not None else None,
        "process_cpu_less_idle_ns": metric_summary(side, process_cpu_less_idle),
        "instance_ns": summary([sample.instance for sample in included if sample.instance is not None]),
        "outputs": sorted({f"{sample.output[0]}x{sample.output[1]}" for sample in included if sample.output[0] is not None}),
        "cpus": dict(sorted(cpus.items(), key=lambda item: -item[1])),
        "energy": energy.side(side),
        "frequencies_mhz": energy.frequencies(side),
    }


def comparison(side: Side, master: Side, energy: Energy, seed: int, resamples: int) -> dict:
    by_block = len(side.units) >= MIN_BLOCKS and len(master.units) >= MIN_BLOCKS
    key = "/".join(str(part) for part in side.key)

    def ratio(own: Units, masters: Units, metric: str, with_interval: bool) -> Optional[dict]:
        numerator, denominator = mean_of(own), mean_of(masters)
        if numerator is None or not denominator:
            return None
        ci = resampled_ratio(own, masters, f"{seed}:{key}:{metric}", resamples) if with_interval else None
        return {"ratio": numerator / denominator, "ci": ci}

    def samples_ratio(metric: Metric, name: str) -> Optional[dict]:
        return ratio(sample_units(side, by_block, metric), sample_units(master, by_block, metric), name, True)

    def energy_ratio(own: Units, masters: Units, name: str) -> Optional[dict]:
        by_blocks = len(own) >= MIN_BLOCKS and len(masters) >= MIN_BLOCKS
        found = ratio(own, masters, name, by_blocks)
        return {**found, "spread": None if by_blocks else block_spread(own, masters)} if found else None

    energies = [energy.side(side), energy.side(master)]
    label, run, operation, source, condition, name = side.key
    paced = operation in PACED
    failed = [side.failed, master.failed]
    failed_elsewhere = [found.failure_reason is not None for found in (side, master)]
    return {
        "device": label,
        "run": run,
        "operation": operation,
        "source": source,
        "condition": condition,
        "side": name,
        "resampled": "blocks" if by_block else "operations",
        "blocks": [len(side.units), len(master.units)],
        "failed": failed,
        "failed_cells": [side.failed_cell, master.failed_cell],
        "failure_reasons": failed_elsewhere,
        "first_frame_only": master.first_frame_only,
        "comparable": not any(failed) and not any(failed_elsewhere) and not master.first_frame_only,
        "paced": paced,
        "wall": None if paced else samples_ratio(wall, "wall"),
        "process_cpu": samples_ratio(process_cpu, "cpu"),
        "caller_worker_cpu": samples_ratio(caller_worker_cpu, "caller-worker"),
        "process_cpu_less_idle": samples_ratio(process_cpu_less_idle, "cpu-less-idle"),
        "energy": energy_ratio(energy.units(side), energy.units(master), "energy"),
        "energy_sum": energy_ratio(energy.sum_units(side), energy.sum_units(master), "energy-sum"),
        "energy_short": any(found is not None and found["short"] for found in energies),
    }


def repeat_report(sides: dict[SideKey, Side], key: SideKey) -> dict:
    label, _, operation, source, condition, name = key

    def wall_mean(run: int, side: str) -> Optional[float]:
        found = sides.get((label, run, operation, source, condition, side))
        return mean_of(sample_units(found, False, wall)) if found is not None else None

    first, repeat = wall_mean(1, name), wall_mean(2, name)
    over_master = []
    for run in (1, 2):
        own, master = wall_mean(run, name), wall_mean(run, "master")
        over_master.append(own / master if name != "master" and own is not None and master else None)
    return {
        "device": label,
        "operation": operation,
        "source": source,
        "condition": condition,
        "side": name,
        "first_mean_ns": first,
        "repeat_mean_ns": repeat,
        "repeat_over_first": repeat / first if first and repeat is not None else None,
        "over_master": over_master,
    }


def excluded_report(side: Side) -> list[dict]:
    codes: dict[int, int] = defaultdict(int)
    for sample in side.samples:
        if sample.excluded not in (0, FAILED):
            codes[sample.excluded] += 1
    label, run, operation, source, condition, name = side.key
    return [
        {"device": label, "run": run, "operation": operation, "source": source, "condition": condition, "side": name, "code": code, "count": count}
        for code, count in sorted(codes.items())
    ]


def failure_report(launches: list[Launch], sides: dict[SideKey, Side], keys: list[SideKey]) -> list[dict]:
    def failure(label: str, run: object, key: str, failed: Optional[int], attempts: Optional[int], reason: Optional[str]) -> dict:
        operation, source, name, condition = (key.split(":") + [""] * 5)[1:5]
        return {"device": label, "run": run, "operation": operation, "source": source, "condition": condition, "side": name, "failed": failed, "attempts": attempts, "reason": reason}

    rows = []
    matched = set()
    for key in keys:
        side = sides[key]
        label, run, operation, source, condition, name = key
        matched.add((label, failure_key(operation, source, name, condition)))
        if side.failed or side.failure_reason is not None:
            rows.append(failure(label, run, failure_key(operation, source, name, condition), side.failed, len(side.samples), side.failure_reason))
    for launch in launches:
        memory = bool(launch.device.get("memory"))
        for key, reason in launch.device.items():
            if key.startswith("failure:") and (memory or (launch.label, key) not in matched):
                rows.append(failure(launch.label, "memory" if memory else None, key, 1 if memory else None, 1 if memory else None, reason))
    return rows


def memory_report(launches: list[Launch], order: Callable[[tuple], tuple]) -> list[dict]:
    measured = {}
    failed = set()
    for launch in launches:
        for operation, source, side, peak, after_reset, after_close in launch.memory:
            measured[(launch.label, operation, source, side)] = (peak, after_reset, after_close)
            if any(key.startswith("failure:") for key in launch.device):
                failed.add((launch.label, operation, source, side))

    def over_reset(value: Optional[int], after_reset: Optional[int]) -> Optional[int]:
        return value - after_reset if value is not None and after_reset is not None else None

    def increases(key: tuple) -> tuple[Optional[int], Optional[int]]:
        peak, after_reset, after_close = measured[key]
        return over_reset(peak, after_reset), over_reset(after_close, after_reset)

    def over_master(own: Optional[int], master: Optional[int]) -> Optional[float]:
        return own / master if own is not None and master is not None and master > 0 else None

    rows = []
    for key in sorted(measured, key=lambda key: order((key[0], 0, key[1], key[2], "", key[3]))):
        peak, after_reset, after_close = measured[key]
        increase, kept = increases(key)
        master = key[:3] + ("master",)
        masters = increases(master) if key[3] != "master" and master in measured else (None, None)
        rows.append(
            {
                "device": key[0],
                "operation": key[1],
                "source": key[2],
                "side": key[3],
                "peak_bytes": peak,
                "after_reset_bytes": after_reset,
                "after_close_bytes": after_close,
                "increase_bytes": increase,
                "increase_over_master": over_master(increase, masters[0]),
                "kept_after_close_bytes": kept,
                "kept_over_master": over_master(kept, masters[1]),
                "failed": key in failed,
            }
        )
    return rows


def launch_report(launch: Launch) -> dict:
    starts = [block.start for block in launch.blocks.values()]
    ends = [block.end for block in launch.blocks.values()]
    return {
        "file": launch.file,
        "launch": launch.number,
        "device": launch.label,
        "memory": launch.device.get("memory", ""),
        "groups": len(launch.groups),
        "samples": len(launch.samples),
        "excluded": sum(1 for sample in launch.samples if sample.excluded != 0),
        "end": list(launch.end) if launch.end else None,
        "span_ns": max(ends) - min(starts) if starts else None,
    }


def checks(launches: list[Launch], sides: dict[SideKey, Side], problems: list[str]) -> list[str]:
    errors = list(problems)
    for launch in launches:
        if launch.end is None:
            errors.append(f"{launch.name}: no END line, so the launch was stopped or cut")
        if "aborted" in launch.device:
            errors.append(f"{launch.name}: aborted: {launch.device['aborted']}")
        if launch.device.get("memory_reset", "0") != "0":
            errors.append(f"{launch.name}: the reset of the peak memory returned {launch.device['memory_reset']}")
        counted = (len(launch.groups), len(launch.samples), sum(1 for sample in launch.samples if sample.excluded != 0))
        if launch.end is not None and launch.end != counted:
            errors.append(f"{launch.name}: END counts {launch.end} differ from the lines read, {counted}")
        sampled = {sample.group for sample in launch.samples}
        errors += [
            f"{launch.name}: group {group.id}, {group.operation}/{group.source}/{group.condition}, has no samples"
            for group in launch.groups.values()
            if group.id not in sampled
        ]
        unblocked = {(sample.group, sample.side, sample.block) for sample in launch.samples} - set(launch.blocks)
        errors += [f"{launch.name}: samples of group {group}, {side}, block {block} have no BLOCK line" for group, side, block in sorted(unblocked)]
    digests: dict[tuple[str, str], set[str]] = defaultdict(set)
    for launch in launches:
        for source in launch.sources:
            digests[(launch.label, source[0])].add(source[5])
    errors += [f"{label}: the source {name} has different digests: {sorted(found)}" for (label, name), found in sorted(digests.items()) if len(found) > 1]
    shown: dict[tuple, dict[str, list[str]]] = defaultdict(dict)
    for side in sides.values():
        label, run, operation, source, condition, name = side.key
        outputs = sorted({f"{sample.output[0]}x{sample.output[1]}" for sample in side.included if sample.output[0] is not None})
        if operation in SHOWING and outputs:
            shown[(label, run, operation, source, condition)][name] = outputs
    for key, outputs in sorted(shown.items()):
        if len({size for sizes in outputs.values() for size in sizes}) > 1:
            errors.append(f"{'/'.join(str(part) for part in key)}: the sides show different sizes: {outputs}")
    return errors


def side_order(launches: list[Launch]) -> Callable[[tuple], tuple]:
    sources: dict[tuple[str, str], int] = {}
    for launch in launches:
        for source in launch.sources:
            sources.setdefault((launch.label, source[0]), len(sources))

    def order(key: tuple) -> tuple:
        label, run, operation, source, condition, side = key
        return (label, run, index_in(OPERATIONS, operation), sources.get((label, source), len(sources)), source, index_in(CONDITIONS, condition), index_in(SIDES, side))

    return order


def analyse(launches: list[Launch], host: Host, trace: Optional[Trace], problems: list[str], seed: int, resamples: int) -> dict:
    order = side_order(launches)
    sides = collect_sides(launches)
    keys = sorted(sides, key=order)
    traced = [launch for launch in launches if trace is not None and trace.covers(launch)]
    baseline = idle_baseline(trace, host.idle + [pause for launch in traced for pause in launch.idle]) if traced else []
    energy = Energy(trace if traced else None, baseline)
    hottest = hottest_cpu(host)
    groups: list[dict] = []
    notes = []
    if trace is not None and not trace.cpu_rails:
        notes.append("the trace has no CPU power rails")
    elif trace is not None and not traced:
        notes.append("no launch of an Android device lies within the trace's power rails")
    elif trace is not None and not baseline:
        notes.append(f"no idle interval of at least {IDLE_MIN_NS / 1e9:g} s, so energy is reported without the idle baseline")
    for launch in launches:
        warm = [group for group in launch.groups.values() if group.thermal not in ("", "0")]
        if warm:
            notes.append(f"{launch.name}: {len(warm)} of {len(launch.groups)} groups started with the thermal status above 0")
        rows = group_rows(launch, hottest)
        groups += rows
        risen = [row for row in rows if row["cpu_rise_c"] is not None and row["cpu_rise_c"] > RISE_LIMIT_C]
        if risen:
            notes.append(f"{launch.name}: {len(risen)} of {len(launch.groups)} groups started more than {RISE_LIMIT_C:g} °C above the hottest CPU's temperature at the start of the run")
    devices: dict[str, dict[str, str]] = {}
    for launch in sorted(launches, key=lambda launch: -len(launch.samples)):
        devices.setdefault(launch.label, launch.device)
    return {
        "resamples": resamples,
        "seed": seed,
        "launches": [launch_report(launch) for launch in launches],
        "devices": devices,
        "sources": [
            {"device": launch.label, "name": name, "format": image_format, "width": width, "height": height, "bytes": size, "sha256": digest}
            for launch in launches
            for name, image_format, width, height, size, digest in launch.sources
        ],
        "energy": {
            "rails": trace.cpu_rails if trace is not None else [],
            "rail_groups": {group: trace.group_rails(group) for group in trace.groups} if trace is not None else {},
            "traced_launches": [f"{launch.file}#{launch.number}" for launch in traced],
            "idle": [
                {"group": item.group, "start_ns": item.start, "end_ns": item.end, "power_mw": item.power["cpu"] * 1e6, "groups_power_mw": {rails: power * 1e6 for rails, power in item.power.items()}}
                for item in baseline
            ],
            "block_trim_ns": BLOCK_TRIM_NS,
        },
        "groups": groups,
        "sides": [side_report(sides[key], energy) for key in keys],
        "comparisons": [
            comparison(sides[key], sides[key[:5] + ("master",)], energy, seed, resamples) for key in keys if key[5] != "master" and key[:5] + ("master",) in sides
        ],
        "repeats": [repeat_report(sides, key) for key in keys if key[1] == 2],
        "excluded": [row for key in keys for row in excluded_report(sides[key])],
        "failed": failure_report(launches, sides, keys),
        "memory": memory_report(launches, order),
        "errors": checks(launches, sides, problems) + screen_errors(launches, host),
        "notes": notes,
    }


def number(value: Optional[float]) -> str:
    if value is None:
        return "-"
    size = abs(value)
    if size >= 100:
        return f"{value:.0f}"
    if size >= 10:
        return f"{value:.1f}"
    if size >= 1:
        return f"{value:.2f}"
    return f"{value:.3f}"


def scaled(value: Optional[float], scale: float) -> str:
    return number(value / scale) if value is not None else "-"


def interval(values: Optional[list[float]], scale: float = 1) -> str:
    return f"[{number(values[0] / scale)}, {number(values[1] / scale)}]" if values else "-"


def ratio_cell(ratio: Optional[dict]) -> str:
    if not ratio:
        return "-"
    ci, spread = ratio["ci"], ratio.get("spread")
    return f"{ratio['ratio']:.2f}" + (f" [{ci[0]:.2f}, {ci[1]:.2f}]" if ci else f" {{{spread[0]:.2f}, {spread[1]:.2f}}}" if spread else "")


def fraction(value: Optional[float], digits: int) -> str:
    return f"{value:.{digits}f}" if value is not None else "-"


def table(header: list[str], rows: list[list[str]]) -> list[str]:
    return ["| " + " | ".join(header) + " |", "|" + "---|" * len(header)] + ["| " + " | ".join(row) + " |" for row in rows] + [""]


def where(row: dict) -> list[str]:
    return [row["operation"], row["source"], row["condition"], row["side"]]


def paced(row: dict) -> str:
    return " paced" if row["paced"] else ""


def first_frame(row: dict) -> str:
    return " first frame" if row["first_frame_only"] else ""


def paced_legend(rows: list[dict]) -> list[str]:
    return ["Paced: both sides play each frame at its frame time, so the wall time contains the frame delays; such sides compare by processor time and energy."] if any(row["paced"] for row in rows) else []


def render_comparisons(rows: list[dict]) -> list[str]:
    compared = [row for row in rows if not row["first_frame_only"]]
    left_out = sorted({"/".join((row["operation"], row["source"])) for row in rows if row["first_frame_only"]})
    columns: list[tuple[str, Callable[[dict], str]]] = [
        ("Wall time", lambda row: "paced" if row["paced"] else ratio_cell(row["wall"])),
        ("Process CPU", lambda row: ratio_cell(row["process_cpu"])),
        ("Caller + worker CPU", lambda row: ratio_cell(row["caller_worker_cpu"])),
    ]
    if any(row["process_cpu_less_idle"] for row in compared):
        columns.append(("Process CPU less idle", lambda row: ratio_cell(row["process_cpu_less_idle"])))
    columns.append(("Energy", lambda row: ratio_cell(row["energy"]) + (" short" if row["energy"] and row["energy_short"] else "")))
    if any(row["energy_sum"] for row in compared):
        columns.append(("Energy, all rails", lambda row: ratio_cell(row["energy_sum"]) + (" short" if row["energy_sum"] and row["energy_short"] else "")))

    def cells(row: dict) -> list[str]:
        ratios = [cell(row) if row["comparable"] or (row["paced"] and name == "Wall time") else "not comparable" for name, cell in columns]
        return where(row) + ratios + [" / ".join(row["failed_cells"]), row["resampled"], f"{row['blocks'][0]} / {row['blocks'][1]}"]

    return (
        [
            "### Sandbox over master",
            "",
            "The ratio of each sandbox side's mean to master's in the same group, with its 95% interval from resampled blocks,",
            f"or from resampled operations where a side has fewer than {MIN_BLOCKS} blocks with samples;",
            f"the energy's interval where both sides have at least {MIN_BLOCKS} blocks with energy, else in braces the lowest and the highest ratio",
            f"of one block of the side over one block of master; short: under {ENERGY_MIN_NS / 1e9:g} s of either side's blocks.",
            "Process CPU: every thread of the process; caller + worker: the calling thread and the sandbox's workers;",
            "less idle: the process less its CPU per second in the pauses before groups, times the operation's wall time.",
            "Failed: the failed operations of the sandbox side and of master in the timed blocks, + when one failed only outside them,",
            "in an energy block or in an operation between other sides' blocks;",
            "a cell with failures is not comparable, as the means leave the failed operations out.",
        ]
        + paced_legend(compared)
        + [""]
        + table(["Operation", "Source", "Condition", "Side"] + [name for name, _ in columns] + ["Failed", "Resampled", "Blocks"], [cells(row) for row in compared])
        + ([f"Left out, as master's side shows only the first frame of the animation: {', '.join(left_out)}.", ""] if left_out else [])
    )


def render_wall(rows: list[dict]) -> list[str]:
    def cells(row: dict) -> list[str]:
        wall = row["wall_ns"] or {}
        within = wall.get("half_width_fraction")
        return where(row) + [
            str(wall.get("n", 0)),
            scaled(wall.get("mean"), 1e6) + paced(row) + first_frame(row),
            scaled(wall.get("sd"), 1e6),
            interval(wall.get("ci"), 1e6),
            f"{within:.1%}" if within is not None else "-",
            scaled(wall.get("median"), 1e6),
            scaled(wall.get("p90"), 1e6),
            scaled(wall.get("min"), 1e6),
            scaled(wall.get("max"), 1e6),
        ]

    return (
        [
            "### Wall time per operation, ms",
            "",
            f"The 95% interval of the mean, by Student's t; Within: its half-width over the mean, which the runner aims to keep within {PRECISION:.0%}.",
        ]
        + paced_legend(rows)
        + [""]
        + table(["Operation", "Source", "Condition", "Side", "n", "Mean", "SD", "95% interval", "Within", "Median", "P90", "Min", "Max"], [cells(row) for row in rows])
    )


def render_processor(rows: list[dict]) -> list[str]:
    def cells(row: dict) -> list[str]:
        process = row["process_cpu_ns"] or {}
        return where(row) + [
            scaled(process.get("mean"), 1e6) + first_frame(row),
            interval(process.get("ci"), 1e6),
            scaled(process.get("sd"), 1e6),
            scaled((row["process_cpu_less_idle_ns"] or {}).get("mean"), 1e6),
            scaled((row["thread_cpu_ns"] or {}).get("mean"), 1e6),
            scaled((row["worker_cpu_ns"] or {}).get("mean"), 1e6),
            scaled((row["caller_worker_cpu_ns"] or {}).get("mean"), 1e6),
            scaled((row["instance_ns"] or {}).get("mean"), 1e6),
            ", ".join(f"{cpu}: {count}" for cpu, count in row["cpus"].items()),
        ]

    return [
        "### Processor time per operation, ms",
        "",
        "Process: every thread of the process; less idle: the process less its CPU per second in the pauses before groups,",
        "when the runner writes it in the IDLE line, times the operation's wall time;",
        "caller: the calling thread; worker: the sandbox's workers; caller + worker: their sum per operation;",
        "instances: creating and freeing sandbox instances; CPUs: the CPU each operation ended on, and how many ended there.",
        "",
    ] + table(
        ["Operation", "Source", "Condition", "Side", "Process", "95% interval", "SD", "Process less idle", "Caller", "Worker", "Caller + worker", "Instances", "CPUs"],
        [cells(row) for row in rows],
    )


def render_energy(rows: list[dict], energy: dict) -> list[str]:
    blocks = "the energy-only blocks of showing a picture and the timed blocks with samples of sending one"
    rails = rows[0]["energy"]["method"] == "rails"
    groups = [group for group in RAIL_GROUPS if any(group in (row["energy"]["groups_uj_per_operation"] or {}) for row in rows)] if rails else ["process"]
    if rails:
        powers = sorted(item["power_mw"] for item in energy["idle"])
        if powers:
            spread = number(powers[0]) if number(powers[0]) == number(powers[-1]) else f"{number(powers[0])} to {number(powers[-1])}"
            baseline = f", less the idle power of each rail group in the nearest of {len(powers)} idle intervals, the pauses before groups and the session's idle phases; CPU {spread} mW."
        else:
            baseline = ", without an idle baseline."
        named = "; ".join(RAIL_NAMES[group] + " " + ", ".join(energy["rail_groups"].get(group, [])) for group in groups)
        text = [
            f"The power rails of the trace in groups: {named};",
            f"summed over {blocks}, each block without its first and last {BLOCK_TRIM_NS / 1e6:g} ms and its operations scaled to the part kept{baseline}",
            "Gross: CPU without the idle baseline; Sum: the groups of the table.",
        ]
        if any(row["energy"]["short"] for row in rows):
            text.append(f"Short: under {ENERGY_MIN_NS / 1e9:g} s of measured blocks, where the edges between the rails' samples weigh most.")
    else:
        text = [f"The process's energy from proc_pid_rusage, summed over {blocks}."]

    def cells(row: dict) -> list[str]:
        side = row["energy"]
        short = " short" if side["short"] else ""
        found = side["groups_uj_per_operation"] or {"process": side["net_uj_per_operation"]}
        return (
            where(row)
            + [scaled(found.get(group), 1000) + short for group in groups]
            + ([scaled(side["sum_uj_per_operation"], 1000) + short, number(side["gross_uj_per_operation"] / 1000)] if rails else [])
            + [
                scaled(side["sd_uj_over_blocks"], 1000),
                str(side["blocks"]),
                number(side["measured_ns"] / 1e9),
                ", ".join(f"{name} {mhz:.0f}" for name, mhz in (row["frequencies_mhz"] or {}).items()) or "-",
            ]
        )

    return ["### Energy per operation, mJ", ""] + text + [""] + table(
        ["Operation", "Source", "Condition", "Side"]
        + [RAIL_NAMES[group] for group in groups]
        + (["Sum", "CPU gross"] if rails else [])
        + [f"SD over blocks, {RAIL_NAMES[groups[0]]}", "Blocks", "Measured, s", "MHz by cluster"],
        [cells(row) for row in rows],
    )


def render_memory(rows: list[dict], device: dict[str, str]) -> list[str]:
    def mib(value: Optional[int]) -> str:
        return scaled(value, 1048576)

    bitmaps = device.get("master_send_bitmaps")
    return [
        "### Peak memory",
        "",
        "One process per measurement, two consecutive operations of the side on the source, under the background condition.",
        "Increase: the peak over both operations less the memory after the peak's reset, the process's own memory before them;",
        "kept after close: the memory after the second operation closed less the same; over master: each over master's of the same",
        "operation and source, where master's is above 0; failed: an operation of the measurement failed.",
    ] + (
        [
            f"Master's send of WebP decodes by ImageDecoder's default allocator, as master's getBitmapFromUri, here into bitmaps of {bitmaps};",
            "VmHWM, the peak read here, leaves out the graphics memory of HARDWARE bitmaps.",
        ]
        if bitmaps
        else []
    ) + [""] + table(
        ["Operation", "Source", "Side", "Peak, MiB", "After reset, MiB", "Increase, MiB", "Increase over master", "Kept after close, MiB", "Kept over master"],
        [
            [row["operation"], row["source"], row["side"], mib(row["peak_bytes"]), mib(row["after_reset_bytes"]), mib(row["increase_bytes"]) + (" failed" if row["failed"] else ""), fraction(row["increase_over_master"], 2), mib(row["kept_after_close_bytes"]), fraction(row["kept_over_master"], 2)]
            for row in rows
        ],
    )


def render_failed(rows: list[dict]) -> list[str]:
    return [
        "### Failed operations",
        "",
        "Per side and condition: the failed operations of the timed blocks, their attempts, and the first reason the runner wrote,",
        "also of a side that failed only outside them, in an energy block or between other sides' blocks; run memory: a peak-memory launch.",
        "",
    ] + table(
        ["Run", "Operation", "Source", "Condition", "Side", "Failed", "Attempts", "Reason"],
        [
            [str(row["run"] or "-")] + where(row) + [str(row["failed"]) if row["failed"] is not None else "-", str(row["attempts"]) if row["attempts"] is not None else "-", (row["reason"] or "-").replace("|", "/")]
            for row in rows
        ],
    )


def render_excluded(rows: list[dict], legend: str) -> list[str]:
    if not rows:
        return ["### Excluded operations", "", "None.", ""]
    return ["### Excluded operations", "", f"Codes: {legend}.", ""] + table(
        ["Run", "Operation", "Source", "Condition", "Side", "Code", "Count"], [[str(row["run"])] + where(row) + [str(row["code"]), str(row["count"])] for row in rows]
    )


def render_repeats(rows: list[dict]) -> list[str]:
    return ["### Repeated groups", "", "The mean wall time of the first run and of the repeat at the end of the session, and each side over master in both.", ""] + table(
        ["Operation", "Source", "Condition", "Side", "First, ms", "Repeat, ms", "Repeat over first", "Over master, first", "Over master, repeat"],
        [
            where(row)
            + [scaled(row["first_mean_ns"], 1e6), scaled(row["repeat_mean_ns"], 1e6), fraction(row["repeat_over_first"], 3)]
            + [fraction(value, 2) for value in row["over_master"]]
            for row in rows
        ],
    )


def render_groups(rows: list[dict]) -> list[str]:
    return [
        "### Groups",
        "",
        "Status and headroom: the thermal status and headroom at the group's start, as the runner read them;",
        "CPU: the hottest CPU sensor of the host's samples at the group's first block; rise: over its value at the first group's.",
        "",
    ] + table(
        ["Order", "Group", "Operation", "Source", "Condition", "Status", "Headroom", "CPU, °C", "Rise, °C"],
        [
            [str(row["order"]), row["group"], row["operation"], row["source"], row["condition"], row["thermal_status"] or "-", fraction(row["headroom"], 3), fraction(row["cpu_c"], 1), fraction(row["cpu_rise_c"], 1)]
            for row in rows
        ],
    )


def render_conditions(device: dict[str, str]) -> list[str]:
    return ["### Conditions", "", "The DEVICE lines of the launch with the most samples.", ""] + table(
        ["Key", "Value"], [[key, value.replace("|", "/")] for key, value in device.items() if not key.startswith("failure:")]
    )


def render_launches(rows: list[dict]) -> list[str]:
    return ["### Launches", "", "Span: from the start of the first block to the end of the last.", ""] + table(
        ["File", "Launch", "Memory", "Groups", "Samples", "Excluded", "END", "Span, s"],
        [
            [Path(row["file"]).name, str(row["launch"]), row["memory"] or "-", str(row["groups"]), str(row["samples"]), str(row["excluded"]), " ".join(map(str, row["end"])) if row["end"] else "none", scaled(row["span_ns"], 1e9)]
            for row in rows
        ],
    )


def render(report: dict) -> str:
    lines = ["# Picture experiment", "", f"Intervals of ratios from {report['resamples']} resamples with the seed {report['seed']}.", ""]
    for label, device in report["devices"].items():
        of_device = {key: [row for row in report[key] if row["device"] == label] for key in ("comparisons", "sides", "memory", "excluded", "failed", "repeats", "groups", "launches")}
        comparisons = [row for row in of_device["comparisons"] if row["run"] == 1]
        sides = [row for row in of_device["sides"] if row["run"] == 1]
        energies = [row for row in sides if row["energy"]]
        thermal = any(row["headroom"] is not None or row["cpu_c"] is not None for row in of_device["groups"])
        lines += [f"## {label}", ""]
        lines += render_comparisons(comparisons) if comparisons else []
        lines += render_wall(sides) + render_processor(sides)
        lines += render_energy(energies, report["energy"]) if energies else []
        lines += render_memory(of_device["memory"], device) if of_device["memory"] else []
        lines += render_failed(of_device["failed"]) if of_device["failed"] else []
        lines += render_excluded(of_device["excluded"], device.get("excluded", "as the runner states"))
        lines += render_repeats(of_device["repeats"]) if of_device["repeats"] else []
        lines += render_groups(of_device["groups"]) if thermal else []
        lines += render_conditions(device) + render_launches(of_device["launches"])
    lines += ["## Checks", ""]
    lines += [f"- error: {error}" for error in report["errors"]]
    lines += [f"- failure: {len(report['failed'])} sides with failed operations, in the tables of failed operations"] if report["failed"] else []
    lines += [f"- note: {note}" for note in report["notes"]]
    if not report["errors"] and not report["failed"] and not report["notes"]:
        lines.append("Every launch ended with END, its counts match its lines, and no check found a problem.")
    return "\n".join(lines) + "\n"


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Tables of the picture experiment from its results files and, for an Android device, its Perfetto trace.")
    parser.add_argument("results", nargs="+", type=Path, help="results files and the session's idle.tsv and monitor.tsv; a line may start with 'EXPERIMENT '")
    parser.add_argument("--trace", type=Path, help="the Perfetto trace of the CPU power rails and cpufreq of an Android device")
    parser.add_argument("--json", type=Path, help="the analysis as JSON")
    parser.add_argument("--markdown", type=Path, help="the tables as Markdown, else on standard output")
    parser.add_argument("--resamples", type=int, default=2000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--strict", action="store_true", help="exit with 1 when a check finds an error or an operation failed")
    parser.add_argument("--allow-failures", action="store_true", help="with --strict, exit with 0 when operations failed and no check found an error")
    args = parser.parse_args(argv)
    launches, host, problems = read_results(args.results)
    if not launches:
        problems.append("no results lines in " + ", ".join(str(path) for path in args.results))
    report = analyse(launches, host, read_trace(args.trace) if args.trace else None, problems, args.seed, args.resamples)
    if args.json:
        args.json.write_text(json.dumps(report, indent=1) + "\n")
    markdown = render(report)
    if args.markdown:
        args.markdown.write_text(markdown)
    else:
        sys.stdout.write(markdown)
    return 1 if args.strict and (report["errors"] or (report["failed"] and not args.allow_failures)) else 0


if __name__ == "__main__":
    sys.exit(main())
