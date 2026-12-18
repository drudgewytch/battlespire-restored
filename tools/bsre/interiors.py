"""Interior buildings (GAME.EXE, code unless marked).

STRU 100 on an object makes it an interior door. RAWD (30 bytes): a 14-byte C string naming an interior .bs6,
then u32 dest (+0x0E: index into the destination table 0x3B6B38), u32 light (+0x12: the interior's ambient is
light x 256), i32 water (+0x16: the interior's water level, 10000 = none) and u32 haze (+0x1A: non-zero picks
HAZE.444, else HAZE.555); those three set the view while the player is inside (0x11181). STRU 101 on a flat is a
destination: RAWD u32 index; the table is filled as each file loads, later entries replacing earlier ones;
index 0 or 666 instead marks the player's start (0x3C338C, used after load at 0x2365C).

At level load (0x234A8) every STRU 100 record whose name was not seen before loads "<name>.bs6" into the same
world (0x2387B), its own coordinates unchanged; a loaded file's records are appended to the same list, so an
interior can name further interiors. Names that are empty, start with '.', or name the main level load nothing.
"""
from __future__ import annotations

import struct
from typing import Callable

from .level import Level, load_level

START_INDICES = (0, 666)   # code (0x248FF): STRU 101 values that mark the start, not a destination


def decode_interior(raw: bytes) -> dict:
    raw = raw.ljust(30, b"\0")
    name = raw[:14].split(b"\0", 1)[0].decode("latin-1")
    dest, light, water, haze = struct.unpack_from("<IIiI", raw, 14)
    return {"name": name, "dest": dest, "light": light, "water": water, "haze": haze}


def _file_name(name: str) -> str:
    """code (0x238C3): a name without '.' gets ".bs6" appended."""
    return name if "." in name else name + ".bs6"


def _records(level: Level) -> list[tuple[int, dict]]:
    from .export_level import _item_records
    out = []
    for o in level.objects:
        rec = _item_records(o.extra).get("interior")
        if rec is not None:
            out.append((o.id, rec))
    return out


def load_order(main: str, read: Callable[[str], Level | None]) -> list[dict]:
    """The interiors a level loads, in the original's order: [{name, door: [level, object id]}], where door is
    the first door naming it (the original remembers it as the interior's 0x16C1AC at load)."""
    main_file = _file_name(main).upper()
    level = read(main)
    if level is None:
        return []
    pending = [(main, oid, rec) for oid, rec in _records(level)]
    seen: set[str] = set()
    order: list[dict] = []
    i = 0
    while i < len(pending):          # code: the count grows as loaded files add records
        owner, oid, rec = pending[i]
        i += 1
        name = rec["name"]
        if not name or name.startswith("."):
            continue
        full = _file_name(name).upper()
        if full == main_file or full in seen:
            continue
        seen.add(full)
        stem = full.rsplit(".", 1)[0]
        inner = read(stem)
        if inner is None:
            continue
        order.append({"name": stem, "door": [owner, oid]})
        pending.extend((stem, o, r) for o, r in _records(inner))
    return order


def destination_table(main: str, order: list[dict], read: Callable[[str], Level | None]) -> dict[int, dict]:
    """Index -> {level, flat}: STRU 101 flats of the main level, then each interior in load order."""
    from .export_level import _item_records
    table: dict[int, dict] = {}
    for name in [main] + [o["name"] for o in order]:
        level = read(name)
        for f in level.flats if level else []:
            idx = _item_records(f.get("extra", [])).get("destination")
            if idx is not None and idx not in START_INDICES:
                table[idx] = {"level": name, "flat": f.get("id")}
    return table


def level_reader(levels) -> Callable[[str], Level | None]:
    """A cached name -> Level reader over BS6.BSA (None when the file is missing or isn't a level)."""
    cache: dict[str, Level | None] = {}
    names = {e.name.upper().removesuffix(".BS6"): e for e in levels.entries if e.name.upper().endswith(".BS6")}

    def read(name: str) -> Level | None:
        key = name.upper()
        if key not in cache:
            try:
                cache[key] = load_level(levels.read(names[key])) if key in names else None
            except Exception:
                cache[key] = None
        return cache[key]
    return read
