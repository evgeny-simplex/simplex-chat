#!/usr/bin/env python3

import importlib.util
import re
import sys
import zipfile
from pathlib import Path

here = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("check_imports", here.parent / "android" / "check-imports.py")
check_imports = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check_imports)

SYSTEM_LIBS = ("libc.so", "libm.so", "libdl.so", "liblog.so")
JNI_PREFIX = "Java_chat_simplex_common_platform_CoreKt_"
EXTERNAL = re.compile(r'^(?:@JvmName\("(\w+)"\) )?external fun (\w+)', re.M)


def main(apk, abi, stubs_dir, core_kt):
    system = set()
    for lib in SYSTEM_LIBS:
        system |= check_imports.dynamic_symbols((Path(stubs_dir) / lib).read_bytes(), lib)[1]
    with zipfile.ZipFile(apk) as z:
        app_imports, app_exports = check_imports.dynamic_symbols(z.read(f"lib/{abi}/libapp-lib.so"), "libapp-lib.so")
        _, core_exports = check_imports.dynamic_symbols(z.read(f"lib/{abi}/libsimplex.so"), "libsimplex.so")
    print(f"libsimplex.so exports {len(core_exports)}: {' '.join(sorted(core_exports))}")
    from_core = sorted(app_imports & core_exports)
    print(f"libapp-lib.so imports {len(app_imports)}, {len(from_core)} from libsimplex.so: {' '.join(from_core)}")
    missing = sorted(app_imports - core_exports - system)
    print(f"libapp-lib.so imports without a definition in libsimplex.so or {stubs_dir}: {len(missing)} {' '.join(missing)}")
    externals = [jvm or name for jvm, name in EXTERNAL.findall(Path(core_kt).read_text())]
    jni = {s[len(JNI_PREFIX):] for s in app_exports if s.startswith(JNI_PREFIX)}
    print(f"Core.kt external functions {len(externals)}, JNI functions of libapp-lib.so {len(jni)}")
    print(f"external functions without a JNI function: {' '.join(n for n in externals if n not in jni)}")
    print(f"JNI functions without an external function: {' '.join(sorted(jni - set(externals)))}")
    return 1 if missing else 0


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit("usage: exports.py <apk> <arm64-v8a|armeabi-v7a> <NDK stubs dir of API 26> <Core.kt>")
    sys.exit(main(*sys.argv[1:]))
