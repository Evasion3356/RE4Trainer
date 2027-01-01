"""Prints types from build/sdk.txt:  python tools/show.py [-s] chainsaw.HitPoint [chainsaw.Item ...]

-s (short) leaves out plain property accessors whose field is listed anyway.
"""
import re
import sys
from pathlib import Path

text = (Path(__file__).resolve().parent.parent / "build" / "sdk.txt").read_text(encoding="utf-8")
names = sys.argv[1:]
short = "-s" in names
for name in names:
    if name == "-s":
        continue
    at = text.find(f"\nT {name} : ")
    if at < 0:
        print(f"No type {name}")
        continue
    end = text.find("\nT ", at + 1)
    found = text[at + 1:end if end > 0 else None].rstrip()
    if short:
        backed = set(re.findall(r"<(\w+)>k__BackingField", found))
        found = "\n".join(line for line in found.split("\n")
                          if not ((m := re.search(r" [gs]et_(\w+)\(", line)) and m[1] in backed))
    print(found)
