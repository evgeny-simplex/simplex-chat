import struct
import sys

label, outputs = sys.argv[1:]
for line in open(outputs):
    name, pipeline, kind, path, length, error, ms = line.rstrip("\n").split("\t")
    size = ""
    if path.endswith(".png"):
        with open(path, "rb") as f:
            width, height = struct.unpack(">II", f.read(24)[16:24])
        size = f"{width}x{height}"
    elif path:
        size = "jpeg"
    print("\t".join(["BYTES", label, name, pipeline, kind, length, size, ms, error]))
