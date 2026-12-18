"""Player swing and weapon tables read from the player's GAME.EXE at conversion time (never stored in
the repo). Addresses are for the GOG GAME.EXE and are sanity-checked on read.

- Mouse-drag swing: the drag direction picks one of 16 sectors (sector 0 = mouse moving down). Per sector:
  swing type (u8 x16), hit-chance argument (u16 x16), damage argument (u16 x16, damage x n/4), swing-time
  base (u16 x16, x 62.5 in the swing-time formula).
- Weapon types: 15 x 24 bytes: weight, hands, ?, damage min, max, skill id.
- Weapon-view animation states: a table of 15 pointers to 19-int records: duration (ms), start time,
  next state (100 end, 101 idle/queued, 102 hold), mode (1 = rotation out and back), X/Y/Z each
  (amplitude, start phase, phase change) in tenths of a unit around (200, -450, -100), then three
  rotations (base, amount) in 2048ths of a turn.
- Skill advancement (0x1E3DF): the per-skill threshold factor (u16 x21, 0x1E576: threshold = trunc(1 + value x
  factor x 2 / 5)), each skill's governing attribute (u32 x21, an attribute index in sheet order, 0x5734A) and
  the message format behind the pointer at 0xE8419.
- Special moves (action 8, 0x4131D): the drag sector -> move table (u8 x16: 0 duck, 1 none, 2 lunge, 3 none;
  0x41381) and the lunge's step script (0x4147C): an int "current step" then 24-byte steps from +4 (progress,
  length, heading offset in 2048ths, turned, turn total, turn rate; length -1 ends; run by 0x414E7).
"""
from __future__ import annotations

import struct

SECTOR_TYPE = 0xDA53E     # u8 x16; the hit (u16 x16) and damage (u16 x16) tables follow at +16 and +48
SWING_BASE = 0xDA58E      # u16 x16, indexed by swing type (5-11), not by sector
WEAPON_TYPES = 0xDB47D    # 15 x 24 bytes
VIEW_STATES = 0xEF7D4     # 15 pointers
SKILL_FACTOR = 0xED4E3    # u16 x21
SKILL_GOVERNING = 0xE8B39  # u32 x21: 0 str, 1 int, 2 wil, 3 agi, 4 end, 5 per, 6 spd, 7 luck
ADVANCE_MSG_PTR = 0xE8419  # pointer to "%s ..." (0x1E4C0)
SPECIAL_SECTORS = 0xEED08  # u8 x16 (0x41381)
LUNGE_SCRIPT = 0xEED18     # int + 24-byte steps (0x4147C, 0x414E7)
BOW_OFFSET = 0xEF828      # 3 floats, tenths of a unit: the bow and nocked arrow off the player (0x49303, /10.0)


def read_combat_tables(img) -> dict:
    types = list(img.read(SECTOR_TYPE, 16))
    if not all(5 <= t <= 11 for t in types):
        raise ValueError("swing sector table not where expected in this GAME.EXE")
    hit = list(struct.unpack("<16H", img.read(SECTOR_TYPE + 16, 32)))
    dmg = list(struct.unpack("<16H", img.read(SECTOR_TYPE + 48, 32)))
    base = list(struct.unpack("<16H", img.read(SWING_BASE, 32)))
    weapons = []
    for k in range(15):
        w, hands, _unk, lo, hi, skill = struct.unpack("<6i", img.read(WEAPON_TYPES + 24 * k, 24))
        weapons.append({"weight": w, "hands": hands, "min": lo, "max": hi, "skill": skill})
    views = []
    for k in range(15):
        ptr = struct.unpack("<I", img.read(VIEW_STATES + 4 * k, 4))[0]
        r = struct.unpack("<19i", img.read(ptr, 76))
        if r[0] <= 0:
            raise ValueError(f"weapon view state {k} has no duration: table not where expected")
        views.append({"duration": r[0], "next": r[2], "mode": r[3], "x": list(r[4:7]), "y": list(r[7:10]),
                      "z": list(r[10:13]), "rot": [list(r[13:15]), list(r[15:17]), list(r[17:19])]})
    bow = list(struct.unpack("<3f", img.read(BOW_OFFSET, 12)))
    return {"sectors": {"type": types, "hit": hit, "damage": dmg, "base": base},
            "weapon_types": weapons, "view_states": views, "bow_offset": bow, "skills": read_skill_tables(img),
            "special_moves": read_special_moves(img)}


def read_special_moves(img) -> dict:
    moves = list(img.read(SPECIAL_SECTORS, 16))
    if not all(0 <= m <= 3 for m in moves) or 0 not in moves or 2 not in moves:
        raise ValueError("special-move sector table not where expected in this GAME.EXE")
    steps = []
    for k in range(8):
        _prog, length, heading, _turned, total, rate = struct.unpack("<6i", img.read(LUNGE_SCRIPT + 4 + 24 * k, 24))
        if length == -1:
            break
        if not (0 < length < 10000 and 0 <= heading < 2048):
            raise ValueError("lunge step script not where expected in this GAME.EXE")
        steps.append([length, heading, total, rate])
    else:
        raise ValueError("lunge step script has no end marker")
    if not steps:
        raise ValueError("lunge step script is empty")
    return {"sector_move": moves, "lunge": steps}


def read_skill_tables(img) -> dict:
    factor = list(struct.unpack("<21H", img.read(SKILL_FACTOR, 42)))
    governing = list(struct.unpack("<21I", img.read(SKILL_GOVERNING, 84)))
    if not all(1 <= f <= 100 for f in factor) or not all(0 <= g <= 7 for g in governing):
        raise ValueError("skill advancement tables not where expected in this GAME.EXE")
    ptr = struct.unpack("<I", img.read(ADVANCE_MSG_PTR, 4))[0]
    msg = img.read(ptr, 64).split(b"\0")[0].decode("latin-1")
    if "%s" not in msg:
        raise ValueError("skill advancement message not where expected in this GAME.EXE")
    return {"factor": factor, "governing": governing, "advance_msg": msg}


def export_combat_tables(game_dir, out) -> None:
    import json
    from pathlib import Path
    from .le import LeImage
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    t = read_combat_tables(LeImage.open(Path(game_dir) / "GAME.EXE"))
    (out / "combat.json").write_text(json.dumps(t, indent=1))
