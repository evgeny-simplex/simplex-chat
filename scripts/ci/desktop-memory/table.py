import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from report import MB, table_rows  # noqa: E402

# Prints the rows of one snapshot's breakdown.json (breakdown.py) as a table, in MB.
# Usage: python3 table.py <breakdown.json>

b = json.load(open(sys.argv[1]))
rows = table_rows(b)
print("| row | MB |\n|---|---|")
for name, value in rows.items():
    print("| %s | %.0f |" % (name, value / MB))
print("| **sum of rows** | %.0f |" % (sum(rows.values()) / MB))
print("| **resident size** | %.0f |" % (b["rss"] / MB))
if b.get("jvm_heap"):
    print("\nJVM heap: used %.0f MB, committed %.0f MB" % (b["jvm_heap"]["used"] / MB, b["jvm_heap"]["committed"] / MB))
g = b.get("ghc")
if g and g.get("heap_live"):
    print("GHC: live %.0f MB at the last major GC, blocks in use %.0f MB, held %.0f MB, resident %.0f MB" %
          (g["heap_live"] / MB, (g["blocks_size"] or 0) / MB, (g["heap_size"] or 0) / MB, rows["GHC heap"] / MB))
