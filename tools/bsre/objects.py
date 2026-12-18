"""Object behaviour records in levels (OBJD sub-records), as the game's controller code reads them.

Each `CTRL` record has a type (IDNB) and int32 parameters (RAWD). Types seen in the game's controller dispatch: 0,
5, 16, 0x95, 261 (0x105), 0x200. Confirmed so far (GAME.EXE): 261 mover: RAWD = dx, dy, dz (world units, XnGine
axes), duration (game time units), then a
       value not yet decoded (114 on level 1 doors; probably the sound). The object moves from its
       start position by the delta over the duration; a flag runs it back (closing).
  16   "use" trigger: objects with it react when the player uses them.
A `LINK` record ties an object to others (panels and levers operate linked movers).
Meaning of type 5 (floats, stalactites) and solidity flags is not decoded yet: everything is solid.
"""
from __future__ import annotations

import struct
from dataclasses import dataclass

from .level import Placed

USE = 16
MOVER = 261


@dataclass(frozen=True)
class DoorSpec:
    delta: tuple[int, int, int]   # world units, XnGine axes
    duration_ms: int              # game time units (taken as milliseconds; see docs)
    sound: int | None             # 5th mover value, unconfirmed meaning
    by_use: bool                  # opens when the player uses it
    locked: bool                  # not decoded yet: always False
    linked: bool                  # operated by another object (panel or lever), not by hand


@dataclass(frozen=True)
class ObjectInfo:
    kind: str                     # "static", "door", "item", "switch", "other"
    solid: bool
    door: DoorSpec | None


def _ctrls(obj: Placed) -> dict[int, tuple[int, ...]]:
    out: dict[int, tuple[int, ...]] = {}
    for rec in obj.extra:
        if rec.get("tag") != "CTRL":
            continue
        fields = {c["tag"]: c for c in rec.get("children", [])}
        kind = fields.get("IDNB", {}).get("value")
        raw = bytes.fromhex(fields.get("RAWD", {}).get("raw_hex", ""))
        if kind is not None:
            out[kind] = struct.unpack(f"<{len(raw) // 4}i", raw[:len(raw) // 4 * 4])
    return out


def classify(obj: Placed) -> ObjectInfo:
    ctrls = _ctrls(obj)
    linked = any(rec.get("tag") == "LINK" for rec in obj.extra)
    if MOVER in ctrls:
        p = ctrls[MOVER] + (0,) * 5
        by_use = USE in ctrls and not linked
        spec = DoorSpec((p[0], p[1], p[2]), p[3], p[4] or None, by_use, False, not by_use)
        return ObjectInfo("door", True, spec)
    if USE in ctrls:
        return ObjectInfo("switch" if linked else "item", True, None)
    if ctrls:
        return ObjectInfo("other", True, None)
    return ObjectInfo("static", True, None)


ROTATOR = 0x200
RELAY = 0x95


def _flags(raw: bytes) -> str:
    """The R/C flag string a mover or rotator keeps in RAWD bytes 16+ (code: upper-cased letters)."""
    return raw[16:].split(b"\0", 1)[0].decode("latin-1").upper() if len(raw) > 16 else ""


def machine_from_extra(extra: list) -> dict | None:
    """Controllers, links and markers of one object or flat: controllers [{type, params, flags, (mover) delta_m +
    duration_ms | (rotator) angles + duration_ms}], links [ids] (LINK IDTY is ignored by the game), sound (STRU
    121), mode (STRU 122: 0 single-player only, 1 multiplayer only), item_only (STRU 103: works only with an item).
    None if it has none."""
    from .level import to_godot_point
    controllers, links, sound, mode, item_only = [], [], None, None, False
    for rec in extra:
        tag = rec.get("tag")
        f = {c["tag"]: c for c in rec.get("children", [])}
        raw = bytes.fromhex(f.get("RAWD", {}).get("raw_hex", ""))
        ints = list(struct.unpack(f"<{len(raw) // 4}i", raw[:len(raw) // 4 * 4]))
        kind = f.get("IDNB", {}).get("value")
        if tag == "CTRL" and kind is not None:
            c = {"type": kind, "params": ints, "flags": ""}
            if kind == MOVER and len(ints) >= 4:
                c.update(flags=_flags(raw), delta_m=[round(v, 4) + 0.0 for v in to_godot_point(ints[:3])],
                         duration_ms=ints[3])
            elif kind == ROTATOR and len(ints) >= 4:
                c.update(flags=_flags(raw), angles=ints[:3], duration_ms=ints[3])
            controllers.append(c)
        elif tag == "LINK" and kind is not None:
            links.append(kind)
        elif tag == "STRU":
            if kind == 121 and ints:
                sound = ints[0]
            elif kind == 122 and ints:
                mode = ints[0]
            elif kind == 103:
                item_only = True
    if not (controllers or links or sound is not None or mode is not None or item_only):
        return None
    return {"controllers": controllers, "links": links, "sound": sound, "mode": mode, "item_only": item_only}


def machine(obj: Placed) -> dict | None:
    return machine_from_extra(obj.extra)
