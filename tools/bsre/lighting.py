"""The original's lighting data (GAME.EXE): haze tables, the flicker
table and per-level lighting settings. Everything is read from the player's install at conversion time."""
from __future__ import annotations

import struct
from pathlib import Path

AMBIENT_CAP = 16128   # code: total light is capped at 16128 (shade level 31)


def flicker_table() -> list[int]:
    """P[256]: srand(1), then rand() & 0xFF with Watcom's rand (code, 0x557E0)."""
    seed, out = 1, []
    for _ in range(256):
        seed = (seed * 0x41C64E6D + 0x3039) & 0xFFFFFFFF
        out.append(((seed >> 16) & 0x7FFF) & 0xFF)
    return out


def read_haze(raw: bytes) -> list[list[list[int]]]:
    """HAZE.nnn: 3 channel tables (R, G, B) x 32 fog rows x 32 input values, u32 each, the 5-bit output
    pre-shifted to the channel's position (R << 10, G << 5, B). Returns [channel][row][input] -> 0..31."""
    vals = struct.unpack(f"<{len(raw) // 4}I", raw[:3 * 32 * 32 * 4])
    shifts = (10, 5, 0)
    return [[[(vals[(c * 32 + r) * 32 + i] >> shifts[c]) & 31 for i in range(32)] for r in range(32)]
            for c in range(3)]


def haze_png(raw: bytes, path: Path) -> None:
    """The haze table as a 32 x 32 RGB image: x = input value, y = fog row, each channel its own table."""
    from PIL import Image
    h = read_haze(raw)
    im = Image.new("RGB", (32, 32))
    for r in range(32):
        for i in range(32):
            im.putpixel((i, r), tuple(h[c][r][i] * 255 // 31 for c in range(3)))
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path)


def level_lighting(columns: list[str]) -> dict:
    """From a LEVELS.TXT line: far/fog distance, fog start (far - 512, or 8 with the 'C' flag), haze table id,
    ambient light (capped)."""
    far = int(columns[2])
    flags = columns[3]
    return {"ambient": min(int(columns[6]), AMBIENT_CAP), "far": far,
            "fog_start": 8 if len(flags) > 2 and flags[2].upper() == "C" else far - 512,
            "haze": columns[5]}


# Flats that are invisible markers (code, 0x256A0-0x2596F: object type 0x22, never drawn).
MARKER_FLATS = {"start", "rstart", "bstart", "restart", "trigger", "stuff", "monster1", "monster2", "user"}


def export_flats(bsi_archive, files: list[str], out: Path) -> list[str]:
    """Drawn flats (everything but markers) as sprites for the original's shading: <NAME>.idx.png,
    <NAME>.lut.png and <NAME>.shade.json with the size word (BHDR bytes 22-23: world size = pixels x word/256,
    code 0x8B840). Returns the names written."""
    import json
    from .bsi import parse_bsi
    from .textures import write_shading
    out = Path(out)
    have = {e.name.upper() for e in bsi_archive.entries}
    written = []
    for f in sorted({str(f).lower() for f in files if f}):
        name = f.upper()
        if f in MARKER_FLATS or name + ".BSI" not in have or name in written:
            continue
        img = parse_bsi(bsi_archive.read(name + ".BSI"))[0]
        h = img.header
        frames = max(h.frames, 1)
        write_shading(out, name, img, img.pixels(), h.width, h.height, frames)
        meta = json.loads((out / f"{name}.shade.json").read_text())
        meta["scale_word"] = h.u8_11[2] | (h.u8_11[3] << 8)
        (out / f"{name}.shade.json").write_text(json.dumps(meta))
        written.append(name)
    return written
