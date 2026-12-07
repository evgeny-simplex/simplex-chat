import struct
import sys
import zipfile

TEST_ONLY = 0x01010272
TYPE_BOOLEAN = 0x12
SIGNATURE_FILES = (".SF", ".RSA", ".DSA", ".EC")


def test_only_offsets(manifest):
    res_ids = []
    off = 8
    while off < len(manifest):
        typ, header_size, size = struct.unpack_from("<HHI", manifest, off)
        if typ == 0x0180:
            res_ids = struct.unpack_from(f"<{(size - header_size) // 4}I", manifest, off + header_size)
        elif typ == 0x0102:
            attr_start, attr_size, attr_count = struct.unpack_from("<HHH", manifest, off + 24)
            for i in range(attr_count):
                attr = off + 16 + attr_start + i * attr_size
                name = struct.unpack_from("<I", manifest, attr + 4)[0]
                data_type = manifest[attr + 15]
                if name < len(res_ids) and res_ids[name] == TEST_ONLY and data_type == TYPE_BOOLEAN:
                    yield attr + 16
        off += size


def is_signature(name):
    return name.startswith("META-INF/") and (name.endswith(SIGNATURE_FILES) or name == "META-INF/MANIFEST.MF")


def main():
    source, target = sys.argv[1:3]
    with zipfile.ZipFile(source) as src, zipfile.ZipFile(target, "w") as dst:
        manifest = bytearray(src.read("AndroidManifest.xml"))
        offsets = list(test_only_offsets(manifest))
        if len(offsets) != 1:
            sys.exit(f"expected one testOnly attribute, found {len(offsets)}")
        print(f"testOnly 0x{struct.unpack_from('<I', manifest, offsets[0])[0]:08x} -> 0x00000000")
        struct.pack_into("<I", manifest, offsets[0], 0)
        copied = 0
        for info in src.infolist():
            if is_signature(info.filename):
                print(f"dropped {info.filename}")
                continue
            data = bytes(manifest) if info.filename == "AndroidManifest.xml" else src.read(info)
            dst.writestr(info, data, compress_type=info.compress_type)
            copied += 1
    with zipfile.ZipFile(source) as src, zipfile.ZipFile(target) as out:
        for info in out.infolist():
            if info.filename != "AndroidManifest.xml" and src.read(info.filename) != out.read(info):
                sys.exit(f"content differs: {info.filename}")
        print(f"{copied} entries, all but AndroidManifest.xml identical in content")


main()
