"""Water data (GAME.EXE, code unless marked).

- The main level's water height is the BS6 top-level chunk WATR (int32; loader 0x232E9 -> 0x23385); 10000 = none.
  Interior files' own WATR chunks are ignored (the interior loader 0x2387B reads only OBJS / LITS / FLAS).
- After load (0x26481) water needs the second letter of LEVELS.TXT column 4 to be 'Y' (0x2669B); the play-number
  rule (none on play 1, 2, 7, 8) is applied by the game (water.gd effective_level).
- The surface is WATER2.BSI (128 x 128, 8 frames of 142 ms) drawn through the blend table WATER.001 (BHDR u7 = 1 =
  blend slot 1, loaded at start-up 0x10FCE -> 0x72A6C). WATER.001 has HAZE.nnn's file layout (R, G, B blocks of 1024
  u32, the 5-bit output pre-shifted), but the span drawer 0xC0880 reads a texel's entries from dword texel x 16
  (blend_entry). WATER.TBL is not read by GAME.EXE (no reference to the name).

- The bob tables (0x3D1AE-0x3D281): the eye offset table at 0xDA43E and the roll table at 0xDA4BE, 32 int32 each.

Writes build/levels/water.json, water2.png (the frames stacked, raw texel values), water2.json and water_001.png.
Everything is read from the player's own install at conversion time.
"""
from __future__ import annotations

import json
import struct
from pathlib import Path

NONE = 10000


def level_water(tree: list, columns: list[str]) -> dict:
    """{"watr": the GNRL child WATR (NONE if absent), "flag": LEVELS.TXT column 4's second letter, upper case}."""
    watr = NONE
    for g in tree:
        if g.get("tag") != "GNRL":
            continue
        for c in g.get("children", []):
            if c.get("tag") == "WATR":
                watr = int(c.get("value", NONE))
    flags = columns[3] if len(columns) > 3 else ""
    return {"watr": watr, "flag": flags[1].upper() if len(flags) > 1 else "N"}


BOB_EYE = 0xDA43E
BOB_ROLL = 0xDA4BE


def read_bob(img) -> dict:
    """{"eye": [32 ints], "roll": [32 ints]} from GAME.EXE (small values: -7..7)."""
    out = {}
    for key, at in (("eye", BOB_EYE), ("roll", BOB_ROLL)):
        vals = list(struct.unpack("<32i", img.read(at, 128)))
        if any(abs(v) > 16 for v in vals):
            raise ValueError("water bob table not where expected in this GAME.EXE")
        out[key] = vals
    return out


def blend_entry(texel: int, value: int) -> tuple[int, int]:
    """(column, row) in WATER.001's 32 x 32 view of the entry a WATER2 texel reads for a 5-bit channel value.

    code (0xC0880): each channel block (R at +0, G at +0x1000, B at +0x2000) is read at texel x 64 + value x 4 bytes,
    so a texel's 32 entries are the dwords from texel x 16: the even texels 2..24 (data) read rows 1..12, and texel 24
    reads the empty row 12 (black). A row past 31 lies outside the table."""
    i = texel * 16 + value
    return i % 32, i // 32


def export_water(game_dir, out) -> dict:
    from PIL import Image

    from .bs6 import parse_bs6
    from .bsa import BsaArchive
    from .bsi import parse_bsi
    from .export_level import read_levels_txt
    from .lighting import haze_png

    gd = Path(game_dir) / "GAMEDATA"
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    from .bsa import open_with_loose
    levels = open_with_loose(gd / "BS6.BSA", ".bs6")   # Dm5-7 are loose
    have = {e.name.upper() for e in levels.entries}
    result: dict = {"levels": {}}
    for stem, entries in read_levels_txt(gd / "LEVELS.TXT").items():
        if stem + ".BS6" not in have:
            continue
        result["levels"][stem] = level_water(parse_bs6(levels.read(stem + ".BS6")), entries[0]["columns"])
    from .le import LeImage
    result["bob"] = read_bob(LeImage.open(Path(game_dir) / "GAME.EXE"))
    (out / "water.json").write_text(json.dumps(result, indent=1))
    img = parse_bsi(BsaArchive.open(gd / "BSI.BSA").read("WATER2.BSI"))[0]
    h = img.header
    frames = max(h.frames, 1)
    Image.frombytes("L", (h.width, h.height * frames), bytes(img.pixels()[:h.width * h.height * frames])) \
        .save(out / "water2.png")
    (out / "water2.json").write_text(json.dumps({"frames": frames, "frame_ms": h.u6, "blend": h.u7}))
    haze_png((gd / "WATER.001").read_bytes(), out / "water_001.png")
    return result


if __name__ == "__main__":
    import sys
    print(export_water(sys.argv[1], sys.argv[2]))
