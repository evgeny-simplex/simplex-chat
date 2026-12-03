#!/usr/bin/env python3

import argparse
import concurrent.futures
import glob
import os
import re
import subprocess
import sys


def members(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] != b"!<arch>\n":
        sys.exit(f"{path}: not an archive")
    pos = 8
    while pos + 60 <= len(data):
        header = data[pos : pos + 60]
        ident = header[:16].decode("ascii").rstrip()
        size = int(header[48:58].decode("ascii").strip())
        body = pos + 60
        if ident.startswith("#1/"):
            n = int(ident[3:])
            name = data[body : body + n].rstrip(b"\0").decode("utf-8", "replace")
            content = data[body + n : body + size]
        else:
            name = ident.rstrip("/")
            content = data[body : body + size]
        if name and not name.startswith("__.SYMDEF") and name not in ("/", "//"):
            yield name, content
        pos = body + size + (size & 1)


def run(cmd, env=None):
    p = subprocess.run(cmd, capture_output=True, text=True, env=env)
    return p.returncode, p.stdout + p.stderr


def sdk_path(env=None):
    return run(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], env)[1].strip()


def clang_path(env=None):
    return run(["xcrun", "--sdk", "iphoneos", "-f", "clang"], env)[1].strip()


def link(clang, sdk, obj, extra=()):
    out = obj + ".dylib"
    cmd = [clang, "-target", "arm64-apple-ios15.0", "-isysroot", sdk, "-dynamiclib", "-Wl,-undefined,dynamic_lookup", *extra, "-o", out, obj]
    code, text = run(cmd)
    if os.path.exists(out):
        os.remove(out)
    if "Assertion failed" in text:
        status = "assert"
    elif code == 0:
        status = "ok"
    else:
        status = "error"
    return status, code, text


def first_line(text, pattern):
    for line in text.splitlines():
        if re.search(pattern, line):
            return line.strip()
    lines = [l.strip() for l in text.splitlines() if l.strip()]
    return lines[0] if lines else ""


def dump(obj, path):
    cmds = [
        ["xcrun", "otool", "-hv", obj],
        ["xcrun", "otool", "-lv", obj],
        ["xcrun", "nm", "-m", "-n", "-a", obj],
        ["xcrun", "nm", "-m", "-p", "-a", obj],
        ["xcrun", "objdump", "--macho", "--section-headers", obj],
        ["xcrun", "objdump", "--macho", "--reloc", obj],
        ["xcrun", "otool", "-rv", obj],
    ]
    with open(path, "w") as f:
        for cmd in cmds:
            code, text = run(cmd)
            f.write(f"$ {' '.join(cmd)}\n{text}\nexit {code}\n\n")


def xcodes():
    found = {}
    for app in sorted(glob.glob("/Applications/Xcode*.app")):
        real = os.path.realpath(app)
        if real not in found:
            found[real] = app
    return list(found.values())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("archives", nargs="+")
    ap.add_argument("--keep", type=int, default=40)
    args = ap.parse_args()

    objdir = os.path.join(args.out, "objects")
    faildir = os.path.join(args.out, "failing")
    os.makedirs(objdir, exist_ok=True)
    os.makedirs(faildir, exist_ok=True)
    clang = clang_path()
    sdk = sdk_path()
    print(f"clang: {clang}\nsdk: {sdk}")
    print(run(["xcrun", "ld", "-v"])[1])

    jobs = []
    for a, archive in enumerate(args.archives):
        count = 0
        for i, (name, content) in enumerate(members(archive)):
            safe = re.sub(r"[^A-Za-z0-9._+-]", "_", name)
            path = os.path.join(objdir, f"{a}-{i}-{safe}")
            with open(path, "wb") as f:
                f.write(content)
            jobs.append((archive, i, name, path))
            count += 1
        print(f"{archive}: {count} members")

    def check(job):
        archive, i, name, path = job
        status, code, text = link(clang, sdk, path)
        return archive, i, name, path, status, code, text

    with concurrent.futures.ThreadPoolExecutor(os.cpu_count() or 4) as ex:
        results = list(ex.map(check, jobs))

    counts = {}
    errors = {}
    failing = []
    with open(os.path.join(args.out, "results.tsv"), "w") as f:
        for archive, i, name, path, status, code, text in results:
            line = first_line(text, r"Assertion failed|error|warning")
            f.write(f"{os.path.basename(archive)}\t{i}\t{name}\t{status}\t{code}\t{line}\n")
            counts[status] = counts.get(status, 0) + 1
            if status == "error":
                errors.setdefault(line, []).append(name)
            if status == "assert":
                failing.append((archive, i, name, path, text))
            elif os.path.exists(path):
                os.remove(path)

    print(f"results: {counts}")
    for line, names in sorted(errors.items(), key=lambda e: -len(e[1]))[:10]:
        print(f"error x{len(names)}: {line} (first: {names[0]})")
    with open(os.path.join(args.out, "failing.txt"), "w") as f:
        for archive, i, name, path, text in failing:
            f.write(f"{os.path.basename(archive)}\t{i}\t{name}\n{text}\n")
            print(f"assert: {os.path.basename(archive)} #{i} {name}")

    apps = xcodes()
    matrix = os.path.join(args.out, "xcodes.tsv")
    with open(matrix, "w") as f:
        for app in apps:
            env = dict(os.environ, DEVELOPER_DIR=os.path.join(app, "Contents/Developer"))
            version = " ".join(run(["xcodebuild", "-version"], env)[1].split())
            ld = first_line(run(["xcrun", "ld", "-v"], env)[1], r"PROJECT:")
            f.write(f"# {app}\t{version}\t{ld}\n")
    for archive, i, name, path, text in failing[: args.keep]:
        dest = os.path.join(faildir, os.path.basename(path))
        os.replace(path, dest)
        dump(dest, dest + ".txt")
        with open(matrix, "a") as f:
            for app in apps:
                env = dict(os.environ, DEVELOPER_DIR=os.path.join(app, "Contents/Developer"))
                c, s = clang_path(env), sdk_path(env)
                for variant, extra in (("prime", ()), ("classic", ("-Wl,-ld_classic",))):
                    status, code, out = link(c, s, dest, extra)
                    f.write(f"{name}\t{os.path.basename(app)}\t{variant}\t{status}\t{code}\t{first_line(out, r'Assertion failed|error')}\n")
    print(open(matrix).read())


if __name__ == "__main__":
    main()
