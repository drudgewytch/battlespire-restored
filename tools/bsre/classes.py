"""Class files (GAMEDATA/CLASSnnn.SCL), read from the player's install ( section 1; nothing stored in the repo).

- Container (writer 0x2FB80 -> tree walk 0x22329, per-object callback 0x2F9B9): the player object and its
  descendants, pre-order, each `u32 size` + the raw object (0x3D-byte header + payload). Header +0 type byte,
  +0x1D object id, +0x39 parent id (the player is 50000 = 0xC350; 0 = the world).
- Types: 0x03 player (852 bytes = 0x3D + 0x317 record; CLASS002 has an older 804-byte chunk, the record cut at
  +0x2E7), 0x09 spell (0x3D + 0x77 template copy), 0x02 item (0x3D + 0x2F3 item struct), 0x33 (the automap mask;
  kept only as its type byte). Object flag 0x10 at header +0x14 = the item was bought on the sheet (0x3BDC3).
- Player record offsets (from the record start): name +0x00, current attributes +0x20, base attributes +0x40
  (Str Int Wil Agi End Per Spd Luck), Wounds +0x6E, skill i at +0x72 + 12i (effective, experience, base), class
  name +0x17A (24), advantages +0x192..+0x1A5 (the 0x38-byte ADV struct at +0x17A), picks +0x1A6 (12, 0xFF
  empty), points +0x20A, sex +0x226 bit 0x08 (female), face +0x23E/+0x23F/+0x240, race +0x25D, level +0x29F.
- Listing (built as the original showed): GAMEDATA/CLASS*.SCL in number order; when `cloud_saves/GAMEDATA/` exists
  (the GOG cloud-save copy the original actually read), a file there replaces the same number and adds new numbers.
"""
from __future__ import annotations

import json
import re
import struct
from pathlib import Path

HEADER = 0x3D
PLAYER, ITEM, SPELL = 0x03, 0x02, 0x09
PLAYER_SIZES = (852, 804)
PLAYER_ID = 50000
ATTRIBUTES = ["str", "int", "wil", "agi", "end", "per", "spd", "luck"]
SKILL_COUNT = 21
# ADV struct fields inside the record (advantages.gd own() keys; offsets = 0x17A + the struct offset)
ADV_BYTES = {"resist": 0x192, "immune": 0x193, "acute_hearing": 0x194, "absorb": 0x195, "rapid": 0x196,
             "regen_health": 0x197, "regen_sp": 0x198, "athleticism": 0x199, "adrenaline": 0x19E, "low_tol": 0x19F,
             "crit_weak": 0x1A0, "no_sp_regen": 0x1A1, "forbidden": 0x1A2, "armour_limit": 0x1A3,
             "no_shield": 0x1A4}
FLAGS = ("acute_hearing", "absorb", "rapid", "regen_health", "regen_sp", "athleticism", "adrenaline", "no_shield")
SELECTED = 0x10   # object header +0x14 flag: bought on the sheet


def _cstr(b: bytes) -> str:
    return b.split(b"\0", 1)[0].decode("latin-1")


def split_objects(data: bytes) -> list[bytes]:
    out, o = [], 0
    while o + 4 <= len(data):
        n = struct.unpack_from("<I", data, o)[0]
        if n < HEADER or o + 4 + n > len(data):
            raise ValueError(f"bad object size {n} at {o:#x}")
        out.append(data[o + 4:o + 4 + n])
        o += 4 + n
    return out


def read_record(r: bytes) -> dict:
    i32 = lambda o: struct.unpack_from("<i", r, o)[0]   # noqa: E731
    adv: dict = {}
    for k, off in ADV_BYTES.items():
        adv[k] = bool(r[off]) if k in FLAGS else r[off]
    adv["no_sp_regen"] = bool(r[0x1A1] & 1)
    adv["sp_mult"] = i32(0x19A)
    adv["material_limit"] = r[0x1A5] + 1   # advantages.gd stores 1-10 (0 = unset)
    return {
        "name": _cstr(r[:0x20]),
        "sex": "F" if r[0x226] & 0x08 else "M",
        "race": r[0x25D],
        "face": [r[0x23E], r[0x23F], r[0x240]],
        "class_name": _cstr(r[0x17A:0x192]),
        "level": r[0x29F],
        "points": i32(0x20A),
        "wounds": i32(0x6E),
        "attributes": {a: i32(0x40 + 4 * k) for k, a in enumerate(ATTRIBUTES)},
        "skills": [i32(0x72 + 12 * k + 8) for k in range(SKILL_COUNT)],
        "skills_effective": [i32(0x72 + 12 * k) for k in range(SKILL_COUNT)],
        "picks": [-1 if b == 0xFF else b for b in r[0x1A6:0x1B2]],
        "advantages": adv,
    }


def read_spell(p: bytes) -> dict:
    return {"id": p[0x20], "name": _cstr(p[:0x20]), "element": p[0x4D], "delivery": p[0x4E],
            "impact": struct.unpack_from("<i", p, 0x6B)[0]}


def read_item(obj: bytes) -> dict:
    p = obj[HEADER:]
    i32 = lambda o: struct.unpack_from("<i", p, o)[0]   # noqa: E731
    stem = _cstr(p[0x22:0x2B])
    t = struct.unpack_from("<H", p, 0x20)[0]
    it = {"type": t, "name": _cstr(p[:0x20]), "material": struct.unpack_from("<H", p, 0x33)[0],
          "condition": i32(0x2B), "max_condition": i32(0x2F), "weight_half": i32(0x35), "qty": max(i32(0x3E), 1),
          "flags": p[0x42], "digit": int(stem[-1]) if stem[-1:].isdigit() else 0,
          "bought": bool(obj[0x14] & SELECTED)}
    if t == 15:
        it["potion"] = i32(0x39)
    if len(p) >= 0x2E6:
        mid = i32(0x2E2)
        if mid:
            it["magic_id"] = mid
            it["charges"] = i32(0x2D2)
            it["max"] = i32(0x2D6)
    return it


def read_scl(data: bytes, name: str = "class file") -> dict:
    objs = split_objects(data)
    if not objs or objs[0][0] != PLAYER:
        raise ValueError(f"{name}: no player object first")
    if len(objs[0]) not in PLAYER_SIZES:
        raise ValueError(f"{name}: player chunk of {len(objs[0])} bytes (expected 852 or 804)")
    rec = read_record(objs[0][HEADER:])
    pid = struct.unpack_from("<I", objs[0], 0x1D)[0]
    spells, items, other = [], [], []
    for o in objs[1:]:
        parent = struct.unpack_from("<I", o, 0x39)[0]
        if o[0] == SPELL and parent == pid:
            spells.append(read_spell(o[HEADER:]))
        elif o[0] == ITEM and parent == pid:
            items.append(read_item(o))
        else:
            other.append(o[0])
    return {"record": rec, "spells": spells, "items": items, "other": other, "player_id": pid}


def class_files(game_dir: Path) -> list[tuple[int, Path, str]]:
    """(number, path, source) in number order; cloud_saves/GAMEDATA overlays GAMEDATA."""
    found: dict[int, tuple[Path, str]] = {}
    for sub, src in (("GAMEDATA", "install"), ("cloud_saves/GAMEDATA", "install-saves")):
        d = Path(game_dir) / sub
        if not d.is_dir():
            continue
        for f in d.iterdir():
            m = re.fullmatch(r"class(\d{3})\.scl", f.name, re.IGNORECASE)
            if m:
                found[int(m.group(1))] = (f, src)
    return [(n, found[n][0], found[n][1]) for n in sorted(found)]


def export_classes(game_dir, out) -> list[dict]:
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    index = []
    for n, path, src in class_files(Path(game_dir)):
        try:
            c = read_scl(path.read_bytes(), path.name)
        except (ValueError, struct.error) as e:   # one damaged file must not empty the class list
            print(f"warning: class file skipped: {e}")
            continue
        rec = dict(c["record"])
        rec.update({"number": n, "source": src, "spells": c["spells"], "items": c["items"]})
        fname = f"class{n:03d}.json"
        (out / fname).write_text(json.dumps(rec, indent=1))
        index.append({"number": n, "file": fname, "class_name": rec["class_name"], "level": rec["level"],
                      "source": src})
    (out / "index.json").write_text(json.dumps(index, indent=1))
    return index
