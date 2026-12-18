"""Items, read from the player's GAME.EXE (nothing stored in the repo).

- 43 item templates of 0x2F2 bytes at 0xDB5FD: name[32], u16 type (0-14 weapons = weapon-type index),
  doll-image stem[9] at +0x22, condition +0x2B / max +0x2F, u16 world-model index +0x33 (table 0xEFD89),
  weight in half units +0x35, potion type +0x39, quantity +0x3E, flags +0x42 (bit0 container, bit3 alternate).
- Materials: names via a pointer table at 0xDA412 (Iron..Daedric); roll thresholds 10 x i32 at 0xEFE29.
- Contents codes: STRU 116 (a, b, c, d) and STRU 105 (b, ?, ?, a) (code 0x26C73).
"""
from __future__ import annotations

import struct

TEMPLATES = 0xDB5FD
TEMPLATE_SIZE = 0x2F2
TEMPLATE_COUNT = 43
MODEL_NAMES = 0xEFD89
MATERIAL_NAMES = 0xDA412
MATERIAL_THRESHOLDS = 0xEFE29


def _cstr(b: bytes) -> str:
    return b.split(b"\0", 1)[0].decode("latin-1")


def read_item_tables(img) -> dict:
    templates = []
    for k in range(TEMPLATE_COUNT):
        r = img.read(TEMPLATES + k * TEMPLATE_SIZE, 0x45)
        model_idx = struct.unpack_from("<H", r, 0x33)[0]
        model_ptr = struct.unpack("<I", img.read(MODEL_NAMES + 4 * model_idx, 4))[0]
        templates.append({
            "index": k, "name": _cstr(r[:32]), "type": struct.unpack_from("<H", r, 0x20)[0],
            "stem": _cstr(r[0x22:0x2B]), "max_condition": struct.unpack_from("<i", r, 0x2F)[0],
            "model": _cstr(img.read(model_ptr, 16)), "weight_half": struct.unpack_from("<i", r, 0x35)[0],
            "potion": struct.unpack_from("<i", r, 0x39)[0], "flags": r[0x42]})
    if templates[0]["name"] != "Dagger":
        raise ValueError("item templates not where expected in this GAME.EXE")
    ptrs = struct.unpack("<10I", img.read(MATERIAL_NAMES, 40))
    return {"templates": templates, "materials": [_cstr(img.read(p, 16)) for p in ptrs],
            "material_thresholds": list(struct.unpack("<10i", img.read(MATERIAL_THRESHOLDS, 40)))}


def decode_contents(v) -> dict:
    """STRU 116 (a, b, c, d) -> {kind, type, magic} (code 0x26C73; c and d are never read)."""
    a, b = (list(v) + [0, 0])[:2]
    if 9001 <= a <= 9052:
        return {"kind": "sigil", "type": None, "magic": a}
    if b == 10000:
        return {"kind": "random_magic", "type": None, "magic": a}
    if a == 10000:
        return {"kind": "random_weapon" if b == 23 else "plain", "type": b, "magic": None}
    return {"kind": "magic", "type": b, "magic": a}


def decode_world_item(v) -> dict:
    """STRU 105 (b, ?, ?, a): the same codes in another order."""
    vals = (list(v) + [0, 0, 0, 0])[:4]
    return decode_contents((vals[3], vals[0]))


def export_items(game_dir, out) -> None:
    import json
    from pathlib import Path
    from .le import LeImage
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "items.json").write_text(json.dumps(read_item_tables(LeImage.open(Path(game_dir) / "GAME.EXE")), indent=1))
