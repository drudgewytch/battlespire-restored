"""The character creation screens, read from the player's install (; nothing stored in the repo). Written to
build/menus/creation.json, the art to build/menus/ui/ (creation_images.json).

Button tables (23-byte records, parallel tooltip pointers; spells.parse_hotspot) come from two loaders:
- 0x32927 / 0x32A3D (eax key handler, edx count, ebx picture name, ecx table, pushed tooltip table): GENDER
  (0x3224C), PICK CLASS (0x33B4C, CLAS00), CHOOSE RACE (0x33FB8, CHAR13; arrow keys 0x34093), CREATE THY FACE
  (0x32C33), CHOOSE CLASS (0x336C0, CLAS01).
- the CharacterMaker's own screen structs (memcpy 0x71343 of count x 23 bytes, then count x 4 tooltip pointers):
  the sheet (0x37456, CHAR00), the skill picker (0x38241, PLST00), SPELLS (0x38DFF), CHOOSE SPELL (0x394CD),
  EQUIPMENT (0x38F87, SLCT00 overlay), MAGIC ITEMS (0x39074), ADVANTAGES (0x3914F; the table starts at 0xEEA0D,
  not 0xEEA15 as first noted). Their page pictures are CHARnn ("char%02d.bsi" 0xD620A) with nn the page passed to
  0x376DC by each opener (code: 0x38E24 2, 0x394FF 3, 0x38FAC 5, 0x39099 7, 0x39174 8).
- NAME THYSELF has no table: its key handler 0x333E5 hit-tests the mouse itself (strict compares): "?" 616-637 x
  2-22, Done 525-568 x 426-473, Cancel 590-634 x 427-473. The name field is 0x16BCA(170, 242, max 31).
- The overwrite question is the picture EXIST0 (0xD52DB, drawn by 0x2000A; the text is in the art).
Help topics are read from each screen's "?" handler (`mov eax, topic` / `xor eax, eax` then a call to 0x20C5D or
0x20D33, `mov edx, pages` before it).
"""
from __future__ import annotations

import json
import re
import struct
from pathlib import Path

from .spells import HOTSPOT_SIZE, _ptr_text, _text, parse_hotspot

HELP_AUTO, HELP_FORCED = 0x20C5D, 0x20D33

# screen: (button table, count, tooltip table, roles); code addresses in the module docstring
_ATTR = ["attr_str", "attr_int", "attr_wil", "attr_agi", "attr_end", "attr_per", "attr_spd", "attr_luck"]
TABLES = {
    "GENDER": (0xEDDC2, 3, 0xE87AD, ["male", "female", "cancel"]),
    "PICKCLASS": (0xEDD66, 4, 0xE879D, ["existing", "new", "cancel", "help"]),
    "RACE": (0xEDE07, 9, 0xE87B9, [f"race{k}" for k in range(6)] + ["done", "cancel", "help"]),
    "FACE": (0xEDED6, 10, 0xE87DD, ["hair_back", "hair_fwd", "eyes_back", "eyes_fwd", "mouth_back", "mouth_fwd",
                                     "randomize", "done", "cancel", "help"]),
    "CHOOSECLASS": (0xEDFBC, 3, 0xE8805, ["done", "cancel", "help"]),
    "SHEET": (0xEE5EB, 25, 0xE84E5, ["name", "wounds_up", "wounds_down", "primary", "major", "minor"] + _ATTR
              + ["misc", "spells", "equipment", "magic", "advantages", "save", "cancel", "done", "points", "wounds",
                 "help"]),
    "PICKER": (0xEEC63, 2, 0xE8605, ["okay", "cancel"]),
    "MISC": (0xEE82A, 2, 0xE8549, ["modify", "exit"]),
    "SPELLS": (0xEE858, 4, 0xE8551, ["add", "delete", "exit", "help"]),
    "CHOOSESPELL": (0xEE8B4, 3, 0xE8561, ["okay", "cancel", "exit"]),
    "EQUIPMENT": (0xEE8F9, 6, 0xE856D, ["select", "deselect", "prev", "next", "exit", "help"]),
    "MAGIC": (0xEE983, 6, 0xE8585, ["select", "deselect", "prev", "next", "exit", "help"]),
    "ADVANTAGES": (0xEEA0D, 26, 0xE859D, ["resist", "immune", "acute_hearing", "absorb", "rapid", "regen_health",
                                           "regen_sp", "athleticism", "adrenaline", "magery_down", "magery_up",
                                           "low_tol", "crit_weak", "no_sp_regen", "no_shield", "armour_down",
                                           "armour_up", "material_down", "material_up", "forbid_sb", "forbid_lb",
                                           "forbid_blunt", "forbid_axe", "forbid_missile", "exit", "help"]),
}
NAME_HANDLER = 0x333E5
NAME_BUTTONS = [("help", (616, 637, 2, 22), 0x3342A), ("done", (525, 568, 426, 473), 0x33470),
                ("cancel", (590, 634, 427, 473), 0x334AF)]   # strict compares: lo < x < hi
PICTURES = {   # screen: (BSI name, the code address that names it)
    "NAME": ("NAME00", 0x33538), "GENDER": ("GENDER", 0x32240), "RACE": ("CHAR13", 0x33FA9),
    "FACE": ("FACE00", 0x32C24), "PICKCLASS": ("CLAS00", 0x33B40), "CHOOSECLASS": ("CLAS01", 0x336B1),
    "SHEET": ("CHAR00", 0x37479), "PICKER": ("PLST00", 0x3820D), "MISC": ("CHAR01", 0x38D80),
    "SPELLS": ("CHAR02", 0x38E24), "CHOOSESPELL": ("CHAR03", 0x394FF), "EQUIPMENT": ("CHAR05", 0x38FAC),
    "MAGIC": ("CHAR07", 0x39099), "ADVANTAGES": ("CHAR08", 0x39174), "OVERWRITE": ("EXIST0", 0x2001F),
}
SCREENS = list(PICTURES)
EXTRA_IMAGES = ["NAME01", "SLCT00", "DLCT00", "BRDR02", "CHAR09", "CHAR10", "BRDR00", "GLOW"]   # overlays
PICTURE_NAMES = {"OVERWRITE": 0xD52DB}
INPUTS = {"name_input": (170, 242, 31, 0x335A6), "class_name_input": (36, 20, 23, 0x37FD2)}   # x, y, max, call

STRINGS = {   # key: pointer slot (text through the pointer)
    "not_enough": 0xE8975, "attr_below_skill": 0xE8B8D, "neg_points": 0xE84C5, "need_name": 0xE84C9,
    "twelve_skills": 0xE84CD, "saving": 0xE8AC5, "saved": 0xE84D1,
}
LITERALS = {"class_entry": 0xD6298, "skill_row": 0xD6217, "bp_spell": 0xD5AE4, "sp_spell": 0xD5ADC}
SKILL_ABOVE = (0xD6238, 0xE8AED)   # sprintf("%s %s.", [0xE8AED], attribute name 0xE8AF5[governing]) at 0x38872
LISTS = {   # key: (pointer table, count)
    "armour_names": (0xE84D5, 4), "material_names": (0xDA412, 10), "element_names": (0xE895D, 5),
    "attr_abbrev": (0xE8B15, 8), "attr_names": (0xE8AF5, 8), "skill_names": (0xE34E9, 21),
}
MAGERY_LABELS = [0xD6276, 0xD627E, 0xD6288, 0xD6290]
LEVEL_BONUS, ARMOUR_TABLE, MATERIAL_TABLE = 0xED524, 0xEE5B3, 0xEE5C3
PICKER_SKIP = 0xEE5AC     # 3 skill ids left out of the picker (0x3B8BE walks ids 0-20 in order)
MAGIC_IDS = 0xEE594       # 12 words: the MAGIC ITEMS records (0x524F6)
RACE_CODES = 0xF103B      # 6 pointers: rd br no hi dk wd
RACE_TEXT = 0x434         # TEXT.RSC record + race (0x342F9)
GUARD = (0xD6217, "%s [%s] : %d%%")


def help_in(img, addr: int, length: int = 0x140) -> list[list[int]]:
    """[topic, pages] for each help call in the routine at addr (up to its first `pop ebp; ret`)."""
    code = img.read(addr, length)
    end = code.find(b"\x5d\xc3")
    code = code[:end] if end > 0 else code
    out = []
    for k in range(len(code) - 5):
        if code[k] != 0xE8:
            continue
        target = addr + k + 5 + struct.unpack_from("<i", code, k + 1)[0]
        if target not in (HELP_AUTO, HELP_FORCED):
            continue
        if k >= 5 and code[k - 5] == 0xB8:
            topic, j = struct.unpack_from("<i", code, k - 4)[0], k - 5
        elif k >= 2 and code[k - 2] in (0x31, 0x33) and code[k - 1] == 0xC0:
            topic, j = 0, k - 2
        else:
            continue
        if j >= 5 and code[j - 5] == 0xBA:
            out.append([topic, struct.unpack_from("<i", code, j - 4)[0]])
    return out


def _table(img, table: int, count: int, tips: int, roles: list[str]) -> dict:
    buttons = []
    for k in range(count):
        h = parse_hotspot(img.read(table + k * HOTSPOT_SIZE, HOTSPOT_SIZE))
        h["addr"] = hex(table + k * HOTSPOT_SIZE)
        h["tooltip"] = _ptr_text(img, tips + 4 * k)
        h["role"] = roles[k]
        buttons.append(h)
    return {"addr": hex(table), "tooltips": hex(tips), "buttons": buttons}


def _count_faces(bsi) -> dict:
    found: dict = {}
    for n in bsi.names():
        m = re.fullmatch(r"([MF])(RD|BR|NO|HI|DK|WD)(HR|EY|MT)(\d{3})\.BSI", n.upper())
        if m:
            found.setdefault((m.group(1).lower(), m.group(2).lower(), m.group(3)), []).append(int(m.group(4)))
    out: dict = {"bodies": ["bd001", "bd901"]}
    for (sex, race, part), nums in found.items():
        e = out.setdefault(sex, {}).setdefault(race, {"hair_first": 0, "first": 1})
        e[{"HR": "hair", "EY": "eyes", "MT": "mouth"}[part]] = len(nums)
        if part == "HR":
            e["hair_first"] = min(nums)
        else:
            e["first"] = min(nums)
    return out


def read_creation(game_dir: Path) -> dict:
    from .bsa import BsaArchive
    from .monsters import _exe
    from .text import parse_rsc
    gd = Path(game_dir)
    img = _exe(gd)
    if _text(img, GUARD[0]) != GUARD[1]:
        raise ValueError("creation strings not where expected in this GAME.EXE")
    tables = {s: _table(img, *spec) for s, spec in TABLES.items()}
    tables["NAME"] = {"addr": hex(NAME_HANDLER), "tooltips": None, "buttons": [
        {"rect": [x0 + 1, y0 + 1, x1 - 1, y1 - 1], "role": role, "addr": hex(a), "tooltip": "", "key": None,
         "flags": [0, 0], "handler": NAME_HANDLER} for role, (x0, x1, y0, y1), a in NAME_BUTTONS]}
    tables["OVERWRITE"] = {"addr": hex(0x2000A), "tooltips": None, "buttons": []}
    help_map: dict[str, list] = {}
    for s, t in tables.items():
        for b in t["buttons"]:
            if b["role"] == "help" and b["handler"]:
                found = help_in(img, b["handler"])
                if found:
                    help_map[s] = found
    strings = {k: {"addr": hex(a), "text": _ptr_text(img, a)} for k, a in STRINGS.items()}
    strings.update({k: {"addr": hex(a), "text": _text(img, a)} for k, a in LITERALS.items()})
    fmt, msg = SKILL_ABOVE
    strings["skill_above_attr"] = {"addr": f"{fmt:#x}+{msg:#x}", "text": _text(img, fmt) % (_ptr_text(img, msg), "%s")}
    strings["overwrite"] = {"addr": hex(PICTURE_NAMES["OVERWRITE"]), "text": _text(img, PICTURE_NAMES["OVERWRITE"]),
                            "picture": "EXIST0"}
    for k, (slot, n) in LISTS.items():
        strings[k] = {"addr": hex(slot), "texts": [_ptr_text(img, slot + 4 * i) for i in range(n)]}
    strings["magery_labels"] = {"addr": hex(MAGERY_LABELS[0]), "texts": [_text(img, a) for a in MAGERY_LABELS]}
    skip = list(img.read(PICKER_SKIP, 3))
    bsi = BsaArchive.open(gd / "GAMEDATA" / "BSI.BSA")
    rsc = parse_rsc((gd / "GAMEDATA" / "TEXT.RSC").read_bytes())
    return {
        "tables": tables,
        "pictures": {s: n for s, (n, _) in PICTURES.items()},
        "picture_addrs": {s: hex(a) for s, (_, a) in PICTURES.items()},
        "help": help_map,
        "strings": strings,
        **{k: {"x": x, "y": y, "max": m, "addr": hex(a)} for k, (x, y, m, a) in INPUTS.items()},
        "level_bonus": list(struct.unpack("<7i", img.read(LEVEL_BONUS, 28))),
        "armour_table": list(struct.unpack("<4i", img.read(ARMOUR_TABLE, 16))),
        "material_table": list(struct.unpack("<10i", img.read(MATERIAL_TABLE, 40))),
        "picker_order": [i for i in range(21) if i not in skip],
        "picker_skip": skip,
        "magic_ids": list(struct.unpack("<12H", img.read(MAGIC_IDS, 24))),
        "race_codes": [_ptr_text(img, RACE_CODES + 4 * k) for k in range(6)],
        "faces": _count_faces(bsi),
        "race_text": ["\n".join(rsc.get(RACE_TEXT + k, [""])) for k in range(6)],
    }


def export_creation(game_dir: Path, out: Path) -> dict:
    """out/creation.json, the creation art to out/ui/ (creation_images.json). out = build/menus."""
    from .bsa import BsaArchive
    from .sprites import _export_images
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    cr = read_creation(Path(game_dir))
    (out / "creation.json").write_text(json.dumps(cr, indent=1))
    bsi = BsaArchive.open(Path(game_dir) / "GAMEDATA" / "BSI.BSA")
    names = sorted(set(cr["pictures"].values()) | set(EXTRA_IMAGES))
    images = _export_images(bsi, names, out / "ui", "creation_images.json")
    export_faces(Path(game_dir), out / "faces")
    return {"creation": cr, "images": images}


FACE_PARTS = {"HR": "hair", "EY": "eyes", "MT": "mouth"}


def export_faces(game_dir: Path, out: Path) -> dict:
    """out/faces.json + PNGs: every body and face part, with its BSI offset (the draw position, research 3), and per
    sex / race the part numbers in archive order (the order the original's file search lists them, 0x3321E; the
    FACE screen starts on the first and its arrows wrap through the list, 0x32C60 / 0x32CC7)."""
    from .bsa import BsaArchive
    from .sprites import _export_images
    bsi = BsaArchive.open(Path(game_dir) / "GAMEDATA" / "BSI.BSA")
    order: dict = {}
    names = []
    for n in bsi.names():
        m = re.fullmatch(r"([MF])(RD|BR|NO|HI|DK|WD)(HR|EY|MT|BD)(\d{3})\.BSI", n.upper())
        if not m:
            continue
        names.append(n.upper()[:-4])
        if m.group(3) == "BD":
            continue
        e = order.setdefault(m.group(1).lower(), {}).setdefault(m.group(2).lower(), {"hair": [], "eyes": [], "mouth": []})
        e[FACE_PARTS[m.group(3)]].append(int(m.group(4)))
    out = Path(out)
    images = _export_images(bsi, names, out, "faces_images.json")
    meta = dict(order)
    meta["images"] = images
    (out / "faces.json").write_text(json.dumps(meta, indent=1))
    return meta
