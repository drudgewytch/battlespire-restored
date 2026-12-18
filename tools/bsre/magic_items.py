"""Magic item records and tables, read from the player's install (nothing stored in the repo).

- Records: TXT.BSA mg0_gen.txt (the random pool) then mg2_spc.txt (by id only), loaded by 0x53577 and parsed by
  0x52EE1. Keywords (case-insensitive): NAME (a quoted suffix; the first and last character are dropped), ID#,
  ITEM (kind for the random maker 0x524F6), SPELL a-e (-1 = none; one value sets a only), APP (skill, value) pairs
  ending at the value 100, ADV codes ending at -1 or the line end (0x53299), USES, LEVEL (never read). An unknown
  keyword is "Bad magic item definition..." (0xD6939).
- GAME.EXE: the 13 artifacts as (template type, record id) pairs at 0xEF874 (checked by 0x5459A), the spell-point
  multipliers of ADV 25-28 (0xEFDED indexed by the code), and the messages below (pointer slots).
"""
from __future__ import annotations

import struct
from pathlib import Path

KEYWORDS = ("name", "id#", "item", "spell", "app", "adv", "uses", "level")
ARTIFACTS = 0xEF874
ARTIFACT_COUNT = 13
WEAPON_CLASS_BITS = 0xEFE91   # code 0x549D8: byte [skill - 14] = the weapon class bit (ADV 31-35), 6 skills
LOOT_ROWS = 0xEF95D          # code (0x53CBA): rows of 17 chance bytes; 0-7 containers by level (0x527CB)
LOOT_ROW_COUNT = 24          # 8 + creature type for creatures (0x466FE; 16 creatures)
POTION_KINDS = 0xE34A3       # code (0x51DC0): 10 potion kinds picked by rand(0..9)
SCROLL_SPELLS = 0xEFE97      # code (0x54AE4): 24 spell ids picked by rand(0..23)
SIGIL_TABLE = 0xEF8CB        # code (0x53E16): per level number, 4 x (cumulative chance, sigil id) at +2 / +4
SP_MULTIPLIERS = 0xEFDED + 4 * 25   # code 0x533F5: dword [code x 4 + 0xEFDED], codes 25-28
MESSAGES = {   # name: pointer slot
    "vaporizes": 0xE86B5, "destroyed": 0xE86B9, "restored": 0xE86A9, "coffer_reverts": 0xE86AD,
    "already_ready": 0xE8699, "water_breathing": 0xE869D, "no_regen": 0xE868D, "sp_full": 0xE8691,
    "sp_restored": 0xE8695, "leave_inventory": 0xE86A1, "not_allowed": 0xE86B1,
    "no_arrows": 0xE8461, "arrow_hits": 0xE8465, "no_more_arrows": 0xE8469, "dies": 0xE8485,
}


def _ints(s: str) -> list[int]:
    out = []
    for tok in s.replace(",", " ").split():
        try:
            out.append(int(tok))
        except ValueError:
            break
    return out


def parse_records(text: str) -> list[dict]:
    recs: list[dict] = []
    cur: dict | None = None
    for raw in text.replace("\r", "").split("\n"):
        line = raw.strip()
        if not line:
            continue
        parts = line.split(None, 1)
        key = parts[0].lower()
        rest = parts[1] if len(parts) > 1 else ""
        if key not in KEYWORDS:
            raise ValueError(f"Bad magic item definition... ({parts[0]!r})")
        if key == "name":
            cur = {"suffix": rest.strip()[1:-1], "id": 0, "kind": 0, "level": 0, "spells": [-1] * 5,
                   "app": {}, "adv": [], "uses": 0}
            recs.append(cur)
            continue
        if cur is None:
            raise ValueError("Bad magic item definition... (no NAME)")
        v = _ints(rest)
        if key == "id#":
            cur["id"] = v[0]
        elif key == "item":
            cur["kind"] = v[0]
        elif key == "level":
            cur["level"] = v[0]
        elif key == "uses":
            cur["uses"] = v[0]
        elif key == "spell":
            cur["spells"] = (v + [-1] * 5)[:5] if len(v) > 1 else [v[0], -1, -1, -1, -1]
        elif key == "adv":
            for c in v:
                if c == -1:
                    break
                cur["adv"].append(c)
        elif key == "app":
            for k in range(0, len(v) - 1, 2):
                if v[k] == 100:
                    break
                if v[k + 1] == 100:
                    break
                cur["app"][str(v[k])] = v[k + 1]
    return recs


def read_magic_tables(game_dir: Path) -> dict:
    from .bsa import BsaArchive
    from .le import LeImage
    gd = Path(game_dir)
    txt = BsaArchive.open(gd / "GAMEDATA" / "TXT.BSA")
    records: dict[str, dict] = {}
    pool: list[int] = []
    for name, src in (("MG0_GEN.TXT", "mg0"), ("MG2_SPC.TXT", "mg2")):
        for r in parse_records(txt.read(name).decode("latin-1")):
            r["source"] = src
            records[str(r["id"])] = r
            if src == "mg0":
                pool.append(r["id"])
    img = LeImage.open(gd / "GAME.EXE")
    vals = struct.unpack(f"<{2 * ARTIFACT_COUNT}i", img.read(ARTIFACTS, 8 * ARTIFACT_COUNT))
    artifacts = [[vals[2 * k], vals[2 * k + 1]] for k in range(ARTIFACT_COUNT)]
    mults = list(struct.unpack("<4i", img.read(SP_MULTIPLIERS, 16)))
    msgs = {}
    for k, slot in MESSAGES.items():
        p = struct.unpack("<I", img.read(slot, 4))[0]
        msgs[k] = img.read(p, 120).split(b"\0", 1)[0].decode("latin-1")
    classes = list(img.read(WEAPON_CLASS_BITS, 6))
    rows = [list(img.read(LOOT_ROWS + 17 * k, 17)) for k in range(LOOT_ROW_COUNT)]
    sigils = []
    for lv in range(9):
        b = SIGIL_TABLE + 16 * lv
        pairs = []
        for j in range(4):
            ch = struct.unpack("<H", img.read(b + 2 + 4 * j, 2))[0]
            sid = struct.unpack("<H", img.read(b + 4 + 4 * j, 2))[0]
            if lv == 0 or not (9001 <= sid <= 9052):
                continue
            pairs.append([ch, sid])
            if ch >= 101:
                break
        sigils.append(pairs)
    loot = {"rows": rows, "potion_kinds": list(img.read(POTION_KINDS, 10)),
            "scroll_spells": list(img.read(SCROLL_SPELLS, 24)), "sigils": sigils}
    return {"records": records, "pool": pool, "artifacts": artifacts, "sp_multipliers": mults, "messages": msgs,
            "weapon_class_bits": classes, "loot": loot}


def export_magic(game_dir, out) -> None:
    import json
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "magic.json").write_text(json.dumps(read_magic_tables(Path(game_dir)), indent=1))
