import gdb

inferior = gdb.selected_inferior()
for reg in ("esp", "ebp"):
    base = int(gdb.parse_and_eval("$" + reg)) & 0xFFFFFFFF
    print(f"words at ${reg} = {base:#x}")
    for i in range(64):
        addr = base + 4 * i
        try:
            word = int.from_bytes(inferior.read_memory(addr, 4).tobytes(), "little")
        except gdb.MemoryError:
            print(f"  {addr:#x}: unreadable")
            break
        sym = gdb.execute(f"info symbol {word:#x}", to_string=True).strip()
        print(f"  {addr:#x}: {word:#010x}  {'' if sym.startswith('No symbol') else sym}")
