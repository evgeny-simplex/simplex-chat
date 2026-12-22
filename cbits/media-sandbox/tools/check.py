import re
import sys

IMPORT = re.compile(r"\b(w2c_env|w2c_wasi__snapshot__preview1)_(\w+)\(struct \1\*")
REPLACED = re.compile(r"^#define (simde_\w+) ", re.M)
IMPORTS = {
    ("w2c_env", "budget"),
    ("w2c_env", "memory"),
    ("w2c_env", "read"),
    ("w2c_env", "rows"),
    ("w2c_wasi__snapshot__preview1", "clock_time_get"),
    ("w2c_wasi__snapshot__preview1", "fd_close"),
    ("w2c_wasi__snapshot__preview1", "fd_seek"),
    ("w2c_wasi__snapshot__preview1", "fd_write"),
    ("w2c_wasi__snapshot__preview1", "proc_exit"),
}


def main():
    source, header, host = sys.argv[1:]
    replaced = {name: 0 for name in REPLACED.findall(open(host).read())}
    for line in open(source):
        for name in replaced:
            replaced[name] += line.count(name + "(")
    for name, calls in replaced.items():
        if not calls:
            sys.exit(f"module.c replaces {name}, which the module's C does not call")
        print(f"{name}: {calls} calls, replaced by module.c")
    imports = set(IMPORT.findall(open(header).read()))
    if imports != IMPORTS:
        sys.exit(f"the module imports {sorted(imports - IMPORTS)} and lacks {sorted(IMPORTS - imports)}")


main()
