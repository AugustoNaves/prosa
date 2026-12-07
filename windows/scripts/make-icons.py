"""Packs the app-<size>.png files drawn by make-icons.swift into icon.ico (PNG entries)."""
import struct
import sys
from pathlib import Path

folder = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
sizes = [16, 24, 32, 48, 64, 128, 256]
images = [(folder / f"app-{s}.png").read_bytes() for s in sizes]
header = struct.pack("<HHH", 0, 1, len(images))
offset = 6 + 16 * len(images)
entries = b""
for size, data in zip(sizes, images):
    dim = 0 if size >= 256 else size
    entries += struct.pack("<BBBBHHII", dim, dim, 0, 0, 1, 32, len(data), offset)
    offset += len(data)
(folder / "icon.ico").write_bytes(header + entries + b"".join(images))
for s in sizes:
    (folder / f"app-{s}.png").unlink()
