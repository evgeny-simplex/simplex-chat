import ctypes
import os
import sys
import tempfile

libs = os.path.abspath(sys.argv[1])
if hasattr(os, "add_dll_directory"):
    os.add_dll_directory(libs)
lib = ctypes.CDLL(os.path.join(libs, sys.argv[2]))

args = [b"simplex", b"+RTS", b"-A64m", b"-H64m"]
argv = (ctypes.c_char_p * (len(args) + 1))(*args, None)
argc = ctypes.c_int(len(args))
pargv = ctypes.cast(argv, ctypes.POINTER(ctypes.c_char_p))
lib.hs_init_with_rtsopts(ctypes.byref(argc), ctypes.byref(pargv))


def function(name, argtypes):
    f = getattr(lib, name)
    f.argtypes = argtypes
    f.restype = ctypes.c_char_p
    return f


print("chat_valid_name:", function("chat_valid_name", [ctypes.c_char_p])(b"alice"))
print("chat_parse_markdown:", function("chat_parse_markdown", [ctypes.c_char_p])(b"*bold* https://simplex.chat"))
prefix = os.path.join(tempfile.mkdtemp(), "simplex_v1")
ctrl = ctypes.c_void_p()
migrate = function("chat_migrate_init", [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.POINTER(ctypes.c_void_p)])
migrated = migrate(prefix.encode(), b"", b"yesUp", ctypes.byref(ctrl))
print("chat_migrate_init:", migrated)
version = function("chat_send_cmd", [ctypes.c_void_p, ctypes.c_char_p])(ctrl, b"/v")
print("chat_send_cmd /v:", version[:600])
print("database files:", sorted(os.listdir(os.path.dirname(prefix))))
sys.stdout.flush()
os._exit(0 if b'"ok"' in migrated and b"versionInfo" in version else 1)
