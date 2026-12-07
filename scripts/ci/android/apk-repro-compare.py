#!/usr/bin/env python3
import hashlib
import pathlib
import sys
import zipfile

FIELDS = ["CRC", "compress_type", "file_size", "compress_size", "date_time", "external_attr", "create_system", "create_version", "extract_version", "flag_bits", "extra"]


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def compare_zips(name, one, two, out):
    h1, h2 = sha256(one), sha256(two)
    if h1 == h2:
        print(f"{name}: equal, sha256 {h1}")
        return True
    print(f"{name}: differ, sha256 {h1} and {h2}, sizes {one.stat().st_size} and {two.stat().st_size}")
    with zipfile.ZipFile(one) as z1, zipfile.ZipFile(two) as z2:
        names1 = [i.filename for i in z1.infolist()]
        names2 = [i.filename for i in z2.infolist()]
        if names1 != names2:
            s1, s2 = set(names1), set(names2)
            print(f"  entry order differs: {len(names1)} and {len(names2)} entries")
            for n in sorted(s1 - s2):
                print(f"  only in the first: {n}")
            for n in sorted(s2 - s1):
                print(f"  only in the second: {n}")
        info2 = {i.filename: i for i in z2.infolist()}
        content = 0
        for i1 in z1.infolist():
            i2 = info2.get(i1.filename)
            if i2 is None:
                continue
            fields = [f for f in FIELDS if getattr(i1, f) != getattr(i2, f)]
            if fields:
                details = ", ".join(f"{f} {getattr(i1, f)!r} / {getattr(i2, f)!r}" for f in fields if f != "extra")
                if "extra" in fields:
                    details += f", extra {i1.extra.hex()[:64]} / {i2.extra.hex()[:64]}"
                print(f"  {i1.filename}: {details}")
            if i1.CRC != i2.CRC or i1.file_size != i2.file_size:
                content += 1
                if content <= 40:
                    target = out / name.replace(" ", "_")
                    for side, z in (("first", z1), ("second", z2)):
                        path = target / side / i1.filename
                        path.parent.mkdir(parents=True, exist_ok=True)
                        path.write_bytes(z.read(i1.filename))
        print(f"  entries with different content: {content}")
    return False


def main():
    results = pathlib.Path(sys.argv[1])
    out = pathlib.Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    builds = {}
    for d in sorted(results.iterdir()):
        if d.is_dir() and d.name.startswith("apk-"):
            _, variant, arch = d.name.split("-")
            builds.setdefault(arch, {})[variant] = d
    status = 0
    for arch, variants in sorted(builds.items()):
        print(f"## {arch}")
        for variant, d in sorted(variants.items()):
            print(f"### build {variant}")
            print((d / "build.txt").read_text())
        if "a" not in variants:
            print("build a missing")
            status = 1
            continue
        for other in ("b", "c", "d"):
            if other not in variants:
                print(f"build {other} missing")
                status = 1
                continue
            final = compare_zips(f"{arch} a {other} release APK", next(variants["a"].glob("simplex-chat-*.apk")), next(variants[other].glob("simplex-chat-*.apk")), out)
            compare_zips(f"{arch} a {other} Gradle APK", next(variants["a"].glob("gradle/*.apk")), next(variants[other].glob("gradle/*.apk")), out)
            if other == "b" and not final:
                status = 1
        print()
    sys.exit(status)


main()
