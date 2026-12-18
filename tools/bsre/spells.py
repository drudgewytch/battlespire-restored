"""Spells, read from the player's GAME.EXE (; nothing stored in the repo).

- 31 spell templates of 0x77 bytes at 0xDA614 (code 0x28A1E, 0x29791, 0x27F4C read them). The same layout is
  used at run time for a cast spell, so a few fields (caster, direction, computed duration and magnitude,
  paid cost) are 0 in the table and filled when a spell is cast.
- The handler for a spell is its id - 1 (code 0x28026: `mov al, [eax+0x20]; dec al`, jump table 0x27FAA).
- School letters "ARDMTI" at 0xED69F; school -> skill id bytes at 0xDA60A (code 0x297AA).
- Delivery cost percentages, 5 x int32 at 0xED6A5 (code 0x297EE).
- Each creature record (bsre.monsters) holds two pointers to zero-terminated byte strings of spell ids:
  +0x74 the usual list, +0x78 a second list used now and then (code 0x47645).
"""
from __future__ import annotations

import json
import struct
from pathlib import Path

TEMPLATES = 0xDA614
TEMPLATE_SIZE = 0x77
TEMPLATE_COUNT = 31
SCHOOL_SKILLS = 0xDA60A
SCHOOL_LETTERS = 0xED69F
DELIVERY_PERCENT = 0xED6A5
CREATURE_SPELLS = 0x74
CREATURE_SPELLS_ALT = 0x78
CREATURE_LEVEL = 0x6C   # the creature's caster level, used for spell durations (report: 0x28A1E reads +0x176)

# --- The spellbook bar (SPMENU), the Command Bar buttons, the dialogs (all addresses code) --------------------------
HOTSPOT_SIZE = 23            # x0, y0, x1, y1 i32, two flag bytes, key scan code (255 none), u32 handler
SPMENU_HOTSPOTS = (0xED5B2, ["icon", "delivery", "element", "hotkey", "det", "cast", "exit", "info", "help"],
                   0xE83AD)  # table, names (by handler: 0x29A36 ... 0x2B4D6), tooltip pointers
COMMAND_BAR_HOTSPOTS = (0xED838, ["sheet", "spellbook", "inventory", "automap", "options", "compass", "help"],
                        0xE8331)
DISPEL_BUTTONS = (0xED584, ["accept", "cancel"], 0xE8411)   # PLST00's buttons (handlers 0x2AE59 / 0x2AED0)
HELP_CALL = 0x20D33          # the help page routine; a "?" handler does mov eax, topic; call HELP_CALL
DET_NAMES = 0xE83A1          # 3 pointers: Any / Organic / Organic Drop
DELIVERY_TOOLTIPS = 0xE83D1  # 5 pointers "Currently set to ..." (rewritten every frame)
ELEMENT_TOOLTIPS = 0xE83E5   # 5 pointers
STRINGS = {                  # name: pointer slot (each a pointer to the text)
    "no_spells": 0xE83FD, "na": 0xE8401, "none": 0xE8405, "anchor_dropped": 0xE8409, "no_anchor": 0xE840D,
    "hotkey_click": 0xE8971, "already_have": 0xE8685, "spell_added": 0xE8689, "nothing_assigned": 0xE8AC1,
    "slowfall": 0xE82ED, "no_monster_hears": 0xE8949, "too_crowded": 0xE8CB1, "teleport_fails": 0xE8BD9,
    "fizzles": 0xE8C8D, "sigil_dead": 0xE8AE1, "no_sigils": 0xE8AE5, "sigil_exhausted": 0xE8AE9,
}
FORMATS = {"list_row": 0xD5ADC, "compass_line": 0xD6974, "magnitude": 0xD5ACA, "hotkey": 0xD5AD8}   # text itself
UI_IMAGES = (["SPMENU"] + [f"DLVR{i:02d}" for i in range(5)] + [f"ELMT{i:02d}" for i in range(5)]
             + ["COMP00", "OVER00", "PLST00", "TELEPORT", "HELP19"])

SPRITES = ([f"CAST{i:02d}" for i in range(5)] + [f"SPEL{i:02d}" for i in range(5)]
           + [f"EXPL{i:02d}" for i in range(5)] + [f"SYMB{i:02d}" for i in range(27)] + ["TWINKLE"])


def parse_template(rec: bytes) -> dict:
    """One 0x77-byte spell record. All offsets are code (see the module docstring)."""
    if len(rec) != TEMPLATE_SIZE:
        raise ValueError(f"spell record must be {TEMPLATE_SIZE} bytes, got {len(rec)}")
    i32 = lambda o: struct.unpack_from("<i", rec, o)[0]   # noqa: E731
    return {
        "name": rec[:32].split(b"\0", 1)[0].decode("latin-1"),
        "id": rec[0x20],                        # 1-based; the effect handler is id - 1
        "delivery_rule": rec[0x21],             # 0 fixed, 1 harmful (never caster only), 2 any
        "icon": rec[0x22],                      # SYMBnn; >= 200 = left out of the creation list
        "duration": {"base": i32(0x23), "plus": i32(0x27), "per_levels": i32(0x2B)},
        "magnitude": {"min": i32(0x2F), "max": i32(0x33), "min_plus": i32(0x37), "max_plus": i32(0x3B),
                      "per_levels": i32(0x3F)},
        "duration_ms": i32(0x43),               # computed when cast (0x28A1E)
        "magnitude_value": i32(0x47),           # computed when cast (0x28A1E)
        "byte_4b": rec[0x4B],                   # equals id - 1 in every template; no reader found yet
        "byte_4c": rec[0x4C],                   # 0 in every template; meaning unknown
        "element": rec[0x4D],                   # 0 fire, 1 ice, 2 poison, 3 electricity, 4 magicka
        "delivery": rec[0x4E],                  # 0 caster, 1 touch, 2 target at range, 3 area around caster, 4 area at range
        "caster": i32(0x4F),                    # pointer at run time
        "direction": [round(v, 6) for v in struct.unpack_from("<3f", rec, 0x53)],   # flight vector at run time
        "base_cost": i32(0x5F),
        "cost": i32(0x63),                      # paid cost at run time (0x29791)
        "school": i32(0x67),                    # index into ARDMTI
        "impact": i32(0x6B),                    # 0 Any, 1 Organic (bounces), 2 Organic Drop (bounces, falls)
        "vertical_speed": i32(0x6F),
        "speed": i32(0x73),
    }


def read_spell_list(img, addr: int, limit: int = 32) -> list[int]:
    """A creature's spell list: a zero-terminated string of spell ids (1-based). addr 0 = no list."""
    if not addr:
        return []
    return list(img.read(addr, limit).split(b"\0", 1)[0])


def read_spell_tables(game_dir: Path) -> dict:
    from .monsters import CREATURE_RECORD, CREATURES, _exe, _find_table
    img = _exe(Path(game_dir))
    templates = [parse_template(img.read(TEMPLATES + k * TEMPLATE_SIZE, TEMPLATE_SIZE))
                 for k in range(TEMPLATE_COUNT)]
    if [t["id"] for t in templates] != list(range(1, TEMPLATE_COUNT + 1)):
        raise ValueError("spell templates not where expected in this GAME.EXE")
    letters = img.read(SCHOOL_LETTERS, 6).decode("latin-1")
    if letters != "ARDMTI":
        raise ValueError("spell school table not where expected in this GAME.EXE")
    base = _find_table(img, b"Scamp\0", b"Vermai\0", CREATURE_RECORD)
    creatures = []
    for k in range(CREATURES):
        rec = img.read(base + k * CREATURE_RECORD, CREATURE_RECORD)
        a, b = struct.unpack_from("<2I", rec, CREATURE_SPELLS)
        creatures.append({"index": k, "name": rec[:32].split(b"\0", 1)[0].decode("latin-1"),
                          "spells": read_spell_list(img, a), "spells_alt": read_spell_list(img, b),
                          "caster_level": struct.unpack_from("<i", rec, CREATURE_LEVEL)[0]})
    return {"templates": templates, "school_letters": letters,
            "school_skills": list(img.read(SCHOOL_SKILLS, 6)),
            "delivery_percent": list(struct.unpack("<5i", img.read(DELIVERY_PERCENT, 20))),
            "creatures": creatures}


def export_spells(game_dir: Path, out: Path) -> dict:
    """Write out/spells.json (templates, tables, creature lists), the spell sprites + out/sprites.json, and the
    spellbook bar's art and tables (export_ui)."""
    from .bsa import BsaArchive
    from .sprites import _export_images
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    tables = read_spell_tables(Path(game_dir))
    (out / "spells.json").write_text(json.dumps(tables, indent=1))
    bsi = BsaArchive.open(Path(game_dir) / "GAMEDATA" / "BSI.BSA")
    _export_images(bsi, SPRITES, out, "sprites.json")
    export_ui(Path(game_dir), out)
    return tables


def parse_hotspot(rec: bytes) -> dict:
    """One 23-byte screen hotspot record (the inventory's 0xEFB5C uses the same layout)."""
    if len(rec) != HOTSPOT_SIZE:
        raise ValueError(f"hotspot record must be {HOTSPOT_SIZE} bytes, got {len(rec)}")
    return {"rect": list(struct.unpack_from("<4i", rec)), "flags": [rec[16], rec[17]],
            "key": None if rec[18] == 255 else rec[18], "handler": struct.unpack_from("<I", rec, 19)[0]}


def help_topic(img, handler: int) -> int | None:
    """The help page a "?" handler opens: the immediate of `mov eax, imm32` right before `call HELP_CALL`."""
    code = img.read(handler, 48)
    for k in range(len(code) - 10):
        if code[k] == 0xB8 and code[k + 5] == 0xE8:
            rel = struct.unpack_from("<i", code, k + 6)[0]
            if handler + k + 10 + rel == HELP_CALL:
                return struct.unpack_from("<i", code, k + 1)[0]
    return None


def _text(img, addr: int) -> str:
    return img.read(addr, 160).split(b"\0", 1)[0].decode("latin-1")


def _ptr_text(img, slot: int) -> str:
    return _text(img, struct.unpack("<I", img.read(slot, 4))[0])


def _hotspots(img, spec) -> list[dict]:
    table, names, tips = spec
    out = []
    for k, name in enumerate(names):
        h = parse_hotspot(img.read(table + k * HOTSPOT_SIZE, HOTSPOT_SIZE))
        h["name"] = name
        h["addr"] = hex(table + k * HOTSPOT_SIZE)
        h["tooltip"] = _ptr_text(img, tips + 4 * k)
        if name == "help":
            h["help_topic"] = help_topic(img, h["handler"])
        out.append(h)
    return out


def read_ui_tables(game_dir: Path) -> dict:
    """The spellbook bar's, Command Bar's and Dispel Magic's hotspots, tooltips and messages, each with its
    GAME.EXE address (values read from the player's install)."""
    from .monsters import _exe
    img = _exe(Path(game_dir))
    if _ptr_text(img, STRINGS["no_spells"]) != "You dont have any spells.":
        raise ValueError("spellbook strings not where expected in this GAME.EXE")
    return {
        "spmenu_hotspots": _hotspots(img, SPMENU_HOTSPOTS),
        "command_bar_hotspots": _hotspots(img, COMMAND_BAR_HOTSPOTS),
        "dispel_buttons": _hotspots(img, DISPEL_BUTTONS),
        "det_names": [_ptr_text(img, DET_NAMES + 4 * k) for k in range(3)],
        "delivery_tooltips": [_ptr_text(img, DELIVERY_TOOLTIPS + 4 * k) for k in range(5)],
        "element_tooltips": [_ptr_text(img, ELEMENT_TOOLTIPS + 4 * k) for k in range(5)],
        "strings": {k: {"addr": hex(a), "text": _ptr_text(img, a)} for k, a in STRINGS.items()},
        "formats": {k: {"addr": hex(a), "text": _text(img, a)} for k, a in FORMATS.items()},
    }


def export_ui(game_dir: Path, out: Path) -> dict:
    """out/ui/<NAME>_<image>_<frame>.png + out/ui/images.json (offsets, sizes, frames), and out/ui.json (tables).
    Returns the image metadata."""
    from .bsa import BsaArchive
    from .sprites import _export_images
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "ui.json").write_text(json.dumps(read_ui_tables(Path(game_dir)), indent=1))
    bsi = BsaArchive.open(Path(game_dir) / "GAMEDATA" / "BSI.BSA")
    return _export_images(bsi, UI_IMAGES, out / "ui", "images.json")
