#!/usr/bin/env python3
import gzip
import json
import pathlib
import sys


def load_json(path):
    with gzip.open(path, "rt") as f:
        return json.load(f)


def nar_hashes(path):
    data = load_json(path)
    if isinstance(data, list):
        return {p["path"]: p.get("narHash") for p in data if p.get("valid", True)}
    return {p: info.get("narHash") for p, info in data.items() if info}


def hashes(path):
    result = {}
    for line in path.read_text().splitlines():
        name, value = line.split(": ")
        result[name] = value
    return result


def outputs(drv):
    return [o["path"] for o in drv["outputs"].values() if "path" in o]


def input_drvs(drv):
    inputs = drv.get("inputDrvs", {})
    return list(inputs.keys())


def compare(variant, arch, one, two):
    print(f"## {variant} {arch}")
    h1 = hashes(one / "hashes.txt")
    h2 = hashes(two / "hashes.txt")
    print(f"seed 1 job: {h1}")
    print(f"seed 2 job: {h2}")
    same_runner = [h["build 1 libsimplex.so"] == h.get("build 2 libsimplex.so") for h in (h1, h2)]
    print(f"build 1 = build 2 on the same runner: {same_runner}")
    print(f"build 1 equal across runners: {h1['build 1 libsimplex.so'] == h2['build 1 libsimplex.so']}")
    print(f"distinct libsimplex.so in all builds: {sorted(set(h1.values()) | set(h2.values()))}")
    if not (one / "paths.json.gz").exists() or not (two / "paths.json.gz").exists():
        return
    n1 = nar_hashes(one / "paths.json.gz")
    n2 = nar_hashes(two / "paths.json.gz")
    drvs = load_json(one / "drvs.json.gz")
    differs = {}
    for drv_path, drv in drvs.items():
        outs = [p for p in outputs(drv) if p in n1 and p in n2]
        if outs:
            differs[drv_path] = any(n1[p] != n2[p] for p in outs)
    differing = [d for d, v in differs.items() if v]
    roots = [d for d in differing if not any(differs.get(i) for i in input_drvs(drvs[d]))]
    print(f"derivations with outputs in both stores: {len(differs)}, differing: {len(differing)}, differing with equal inputs: {len(roots)}")
    for d in sorted(roots):
        print(f"  root: {d}")
    print()


def main():
    root = pathlib.Path(sys.argv[1])
    groups = {}
    for d in sorted(root.iterdir()):
        if not d.is_dir() or not d.name.startswith("repro-"):
            continue
        _, variant, arch, seed = d.name.split("-")
        groups.setdefault((variant, arch), {})[seed] = d
    for (variant, arch), seeds in sorted(groups.items()):
        if "1" in seeds and "2" in seeds:
            compare(variant, arch, seeds["1"], seeds["2"])
        else:
            print(f"## {variant} {arch}: missing jobs {sorted(seeds)}")


main()
