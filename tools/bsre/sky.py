"""The original's sky (GAME.EXE). LEVELS.TXT column 4 names the sky image (xxxx: none;
0x262D7 -> sky_init 0x71C00). The sky is a horizontal textured plane above the eye at a height set by the
level's slot (jump table at 0x263CF: Lv2 400 units; Lv3, Lv5-Lv8 600; others none), the 256x256 image tiled
(u = x/2 - z/2, v = -x/2 - z/2 texels, game units), drifting 1 texel per 150 ms in u and v (0x6A89E / 0x72198),
drawn unlit and unhazed behind everything; the plane reaches 50 x the far distance."""
from __future__ import annotations

import json
from pathlib import Path

## Map kit: the other sky-like images in BSI.BSA, converted too so a map's "sky" key can use them (no original level
## names them): the starry night, night clouds, the streaked olive sky and two cloud skies.
EXTRA_SKIES = ("STRSKY", "TSKY00", "L8SKY", "BSSKY", "SKYBAK")
HEIGHTS = {"LV2": 400, "LV3": 600, "LV5": 600, "LV6": 600, "LV7": 600, "LV8": 600}


def sky_info(entry: dict) -> dict | None:
    name = entry.get("sky")
    height = HEIGHTS.get(str(entry.get("slot", "")).upper())
    if not name or height is None:
        return None
    return {"image": name.upper().split(".")[0], "height": height}


def export_skies(game_dir: Path, out: Path) -> list[str]:
    """Every sky image LEVELS.TXT names, and EXTRA_SKIES, as PNG into out/ (plus sky.json)."""
    from .bsa import BsaArchive
    from .export_level import read_levels_txt
    from .sprites import _export_images
    gd = Path(game_dir) / "GAMEDATA"
    names = sorted({e["sky"].upper().split(".")[0] for entries in read_levels_txt(gd / "LEVELS.TXT").values()
                    for e in entries if e.get("sky")})
    bsa = BsaArchive.open(gd / "BSI.BSA")
    have = {n.upper().split(".")[0] for n in bsa.names()}
    names = sorted(set(names) | {n for n in EXTRA_SKIES if n in have})
    _export_images(bsa, names, Path(out), "sky.json")
    return names
