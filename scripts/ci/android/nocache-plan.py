import concurrent.futures
import json
import re
import sys
import time
import urllib.error
import urllib.request

drvs_path, target, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
caches = {"nixos": ["https://cache.nixos.org"], "zw3rk": ["https://cache.nixos.org", "https://cache.zw3rk.com", "https://cache.iog.io"]}

with open(drvs_path) as f:
    drvs = json.load(f)

paths = sorted({o["path"] for d in drvs.values() for o in d["outputs"].values() if "path" in o})
print(f"{len(drvs)} derivations, {len(paths)} output paths")


def narinfo(cache, path):
    url = f"{cache}/{path[len('/nix/store/'):].split('-', 1)[0]}.narinfo"
    error = None
    for attempt in range(8):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, method="HEAD", headers={"User-Agent": "Nix/2.22.0"}), timeout=30) as r:
                return r.status == 200
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return False
            error = e
        except Exception as e:
            error = e
        time.sleep(2 ** attempt)
    raise RuntimeError(f"no answer for {url}: {error}")


present = {}
missing = paths
for cache, threads in [("https://cache.nixos.org", 32), ("https://cache.zw3rk.com", 4), ("https://cache.iog.io", 4)]:
    with concurrent.futures.ThreadPoolExecutor(threads) as pool:
        for path, ok in zip(missing, pool.map(lambda p: narinfo(cache, p), missing)):
            present[(cache, path)] = ok
    for path in paths:
        present.setdefault((cache, path), False)
    missing = [p for p in missing if not present[(cache, p)]]
    print(f"{cache}: {len(missing)} of {len(paths)} output paths in none of the caches checked so far")


def plan(config):
    substituters = caches[config]
    built = {}

    def visit(drv, outputs):
        d = drvs[drv]
        wanted = [d["outputs"][o]["path"] for o in outputs if "path" in d["outputs"][o]]
        if all(any(present[(c, p)] for c in substituters) for p in wanted):
            return
        if drv in built:
            return
        built[drv] = d
        for dep, spec in d["inputDrvs"].items():
            visit(dep, spec["outputs"])

    visit(target, list(drvs[target]["outputs"].keys()))
    return built


result = {}
for config in caches:
    built = plan(config)
    fixed = sorted(d["name"] for d in built.values() if any("hash" in o for o in d["outputs"].values()))
    names = sorted(d["name"] for d in built.values())
    ghcs = sorted(n for n in names if re.fullmatch(r"(.*-)?ghc-\d+\.\d+\.\d+(-llvm)?", n))
    result[config] = {"count": len(built), "fixed-output": fixed, "compilers": ghcs, "names": names, "drvs": sorted(built)}
    print(f"\n{config}: {len(built)} derivations to build, {len(fixed)} of them fixed-output downloads")
    print(f"  compilers: {' '.join(ghcs)}")

only_nixos = sorted(set(result["nixos"]["names"]) - set(result["zw3rk"]["names"]))
print(f"\nbuilt without zw3rk only ({len(only_nixos)}): {' '.join(only_nixos)}")
with open(out_path, "w") as f:
    json.dump(result, f, indent=1)
