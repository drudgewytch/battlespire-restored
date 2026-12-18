"""The inventory screen's paper doll and hotspots, read from the player's install (nothing stored in the repo).

- Doll overlays: every worn item with a doll stem is
  drawn as "<g><kind><nnn>.BSI" at the BSI's own offset on the portrait composite. Kinds: wpns (weapons 6NN),
  hlmt, brst, pldn, grev, boot, gaun (armour) and armb, cape, pnts, shrt (clothes). The variants are whatever the
  archive holds per sex (the original picks among existing files, 0x52CB4).
- Hotspots: 22 records of 23 bytes at 0xEFB5C (the menus' layout, spells.parse_hotspot) with tooltip pointers
  22 x 4 at 0xE8619.

Output: out/doll.json {"images": {NAME: [{offset, size, frames}]}, "variants": {sex: {kind: [numbers]}},
"names": {NAME: the BSI's NAME text}} plus the
PNGs, and out/inventory_ui.json {"hotspots": [...]}.
"""
from __future__ import annotations

import json
import re
from pathlib import Path

KINDS = ("wpns", "hlmt", "brst", "pldn", "grev", "boot", "gaun", "armb", "cape", "pnts", "shrt")
DOLL_RE = re.compile(r"([MF])(" + "|".join(k.upper() for k in KINDS) + r")(\d{3})\.BSI")
HOTSPOTS, HOTSPOT_COUNT, TOOLTIPS = 0xEFB5C, 22, 0xE8619


def doll_names(names) -> list[str]:
    return sorted(n.upper()[:-4] for n in names if DOLL_RE.fullmatch(n.upper()))


def variants(names: list[str]) -> dict:
    out: dict = {"m": {k: [] for k in KINDS}, "f": {k: [] for k in KINDS}}
    for n in names:
        m = DOLL_RE.fullmatch(n + ".BSI")
        out[m.group(1).lower()][m.group(2).lower()].append(int(m.group(3)))
    for s in out.values():
        for k in s:
            s[k].sort()
    return out


def read_inventory_ui(game_dir: Path) -> dict:
    from .monsters import _exe
    from .spells import HOTSPOT_SIZE, parse_hotspot, _ptr_text
    img = _exe(Path(game_dir))
    hs = []
    for k in range(HOTSPOT_COUNT):
        h = parse_hotspot(img.read(HOTSPOTS + k * HOTSPOT_SIZE, HOTSPOT_SIZE))
        h["tooltip"] = _ptr_text(img, TOOLTIPS + 4 * k)
        hs.append(h)
    if hs[12]["rect"] != [0, 0, 300, 479]:
        raise ValueError("inventory hotspots not where expected in this GAME.EXE")
    return {"hotspots": hs}


def export_doll(game_dir: Path, out: Path) -> dict:
    from .bsa import BsaArchive
    from .sprites import _export_images
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    bsi = BsaArchive.open(Path(game_dir) / "GAMEDATA" / "BSI.BSA")
    names = doll_names(bsi.names())
    images = _export_images(bsi, names, out, "doll_images.json")
    from .bsi import parse_bsi
    # code (0x52CB4): an armour or clothes item takes its BSI's NAME text as its name; the data ends in a stray '"'
    texts = {n: (parse_bsi(bsi.read(n + ".BSI"))[0].name or "").replace('"', "").strip() for n in names}
    meta = {"images": images, "variants": variants(names), "names": texts}
    (out / "doll.json").write_text(json.dumps(meta, indent=1))
    _export_images(bsi, ["FRAM00"], out, "frame.json")   # the Command Bar face's frame (0x567B0-0x56901)
    if (Path(game_dir) / "GAME.EXE").is_file():
        (out / "inventory_ui.json").write_text(json.dumps(read_inventory_ui(Path(game_dir)), indent=1))
    return meta
