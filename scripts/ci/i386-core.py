import gdb

inferior = gdb.selected_inferior()


def word(addr):
    return int.from_bytes(inferior.read_memory(addr, 4).tobytes(), "little")


def symbol(value):
    sym = gdb.execute(f"info symbol {value:#x}", to_string=True).strip()
    return "" if sym.startswith("No symbol") else sym


def dump(start, length):
    data = inferior.read_memory(start, length).tobytes()
    for row in range(0, length, 16):
        chunk = data[row : row + 16]
        text = "".join(chr(b) if 32 <= b < 127 else "." for b in chunk)
        print(f"  {start + row:#010x}: {chunk.hex(' ')}  {text}")


esp = int(gdb.parse_and_eval("$esp")) & 0xFFFFFFFF
try:
    for i in range(16):
        if "memCopy_info" in symbol(word(esp + 4 * i)):
            dst, src, n = (word(esp + 4 * (i + k)) for k in (1, 2, 3))
            print(f"memCopy dst={dst:#x} src={src:#x} n={n:#x}")
            dump(src - 128, 192)
            break
except gdb.MemoryError as e:
    print(f"memCopy arguments unreadable: {e}")

for reg in ("esp", "ebp"):
    base = int(gdb.parse_and_eval("$" + reg)) & 0xFFFFFFFF
    print(f"words at ${reg} = {base:#x}")
    for i in range(64):
        addr = base + 4 * i
        try:
            value = word(addr)
        except gdb.MemoryError:
            print(f"  {addr:#x}: unreadable")
            break
        print(f"  {addr:#x}: {value:#010x}  {symbol(value)}")
