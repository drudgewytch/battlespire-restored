"""The front end, options bar, SCREEN SIZE, CONTROLS and help pages, read from the player's install (; nothing stored
in the repo).

- Button records are 23 bytes (x0, y0, x1, y1 i32, two flag bytes, hot-key scancode (255 none), u32 handler), with
  a parallel table of tooltip pointers (code 0x32927 / 0x32A3D; same layout as spells.parse_hotspot).
- The default key table 0xE8229 is 26 int32 PC set-1 scancodes, mouse buttons -1 (M1), -2 (M2), -4 (M3)
  (code 0x105BB, the DEFAULT button 0x1F703).
- Key names: 89 pointers at 0xE80C5 (one per scancode, code 0x1FAFD); mouse names 0xED50E indexed by -code
  (0x1FB24). Reserved keys 0xE8291: int32 list ending in 255 (Esc, F1-F8).
- FADE.DAT (GAMEDATA): 19,200 int16 x values, 8 steps of 2,400 (code 0x36367). Copied to build/menus/fade.bin.
- Help pages HELPnn.BSI; the topic -> page count comes from the (topic, pages) arguments of every call to the
  help routines 0x20C5D (auto) and 0x20D33 (forced).
"""
from __future__ import annotations

import json
import shutil
import struct
from pathlib import Path

from .spells import HOTSPOT_SIZE, help_topic, parse_hotspot, _ptr_text, _text

# name: (button table, count, tooltip table); all code addresses (MULT02 / MULT00 tables are the
# pointers 0x31BFC / 0x31CEC pass to 0x32927)
TABLES = {
    "MULT01": (0xEDBC8, 3, 0xE8751),
    "MULT02": (0xEDC0D, 3, 0xE875D),
    "MULT00": (0xEE001, 3, 0xE8811),
    "OPTIONS": (0xED8DC, 11, 0xE82F9),
    "SCREEN00": (0xED9D9, 3, 0xE8325),
    "CONTROLS": (0xED3B8, 13, 0xE842D),
}
DEFAULT_KEYS = 0xE8229
KEY_NAMES = 0xE80C5
MOUSE_NAMES = 0xED50E
RESERVED = 0xE8291
STRINGS = {"rebind_status": 0xD12C5, "rebind_prompt": 0xD130A, "reserved_key": 0xD134B, "duplicates": 0xD12EA,
           "network": 0xD09C9}
HELP_AUTO, HELP_FORCED = 0x20C5D, 0x20D33
# Childguard (flag 0x16FFCE set when C:\SPIRE.GRD exists, 0x11319). The name swaps at level load (0x255C9-0x25681): a
# flat whose name starts with the first `length` characters of the match string takes the replacement BSI; the first
# only on play numbers 7 and 8 (0x255B3). Hit blood (7 sites, 0x42EE8...0x43886): the on / off BSIs. The sheet /
# inventory body (0x56554): the clothed format string. Talking heads (0x5AE03): the clip name's character 6 becomes
# '9' when that clip exists (else back to '0').
CHILDGUARD_SWAPS = [(0xD588C, 0xD5894, 6, [7, 8]), (0xD58A1, 0xD58A8, 6, []), (0xD58B5, 0xD58BC, 6, []),
                    (0xD58C9, 0xD58D2, 8, [])]
CHILDGUARD_BLOOD = (0xD64E7, 0xD64F2)
CHILDGUARD_BODY = 0xD69CE
FADE_FILE = "GAMEDATA/FADE.DAT"
FADE_STEPS, FADE_STEP_LEN = 8, 2400
IMAGES = (["MULT00", "MULT01", "MULT02", "LOADING", "OPTIONS", "OPTNON00", "OPTN07", "OPTN08", "SURE00",
           "SCREEN00", "SCREEN01", "SCREEN02", "CONTROLS", "VIEW", "CURSOR", "MREV00", "HYES00", "HNO000",
           "CURS00", "COMP01", "CSCR00", "CSCR01"] + [f"HELP{n:02d}" for n in range(23)])
# The character sheet (open 0x558DC, close 0x55ADC, per-frame 0x55B55, rows 0x55E04, row 0x56057). One 17-button table
# serves both modes: the open copies 0x187 bytes from 0xF0EB4 and 0x44 tooltip bytes from 0xE835D into the screen
# struct (0x55A26 / 0x55A3A) and sets the count 0x11 (0x55A0D); the mode flag 0x3FC1EE (advance when the argument is
# non-zero, 0x55936) gates the handlers instead. Every number below is read from the code immediates at the listed
# addresses (each checked against its opcode byte).
SHEET_BUTTONS = {"automap": 0, "inventory": 1, **{f"attr{k}": 2 + k for k in range(8)}, "exit": 10,
                 "spell_points": 11, "wounds": 12, "encumbrance": 13, "help": 14, "skill_down": 15, "skill_up": 16}
SHEET_STRINGS = {   # key: (kind, address): "ptr" = a pointer slot (addr; text_addr = its target), "lit" = the text
    "skill_up": ("ptr", 0xE8419),          # the skill-increased message (text 0xD12AB), advancement by use
    "skill_above_attr_lead": ("ptr", 0xE8AED),
    "attr_below_skill": ("ptr", 0xE8B8D),  # 0x563FD
    "not_enough": ("ptr", 0xE8975),        # 0x57318
    "row": ("lit", 0xD69BF),               # the sheet's row: name, attribute abbreviation, value (0x5608B)
    "points": ("lit", 0xD69AE),            # spell points and wounds cur/max (0x55C79, 0x55CB9)
    "encumbrance": ("lit", 0xD69B4),       # whole, tenth (5 or 0), max (0x55D23)
}
SKILL_ABOVE_FORMAT = 0xD6A29   # sprintf(format, [0xE8AED], attribute name 0xE8AF5[governing 0xE8B39]) at 0x572C3
ATTR_NAMES = 0xE8AF5
SNEK = 0xD0364                 # "snek00" loaded at start-up into 0x16CCF6 (0x104C3); the art goes with the HUD
                               # export (sprites.HUD_IMAGES, build/hud), only the name and positions are here


def decode_table(img, table: int, count: int, tips: int) -> list[dict]:
    out = []
    for k in range(count):
        h = parse_hotspot(img.read(table + k * HOTSPOT_SIZE, HOTSPOT_SIZE))
        h["addr"] = hex(table + k * HOTSPOT_SIZE)
        h["tooltip"] = _ptr_text(img, tips + 4 * k)
        h["tooltip_addr"] = hex(tips + 4 * k)
        out.append(h)
    return out


def copied_table(img, table_at: int, tips_at: int) -> list[dict]:
    """A screen whose open copies its hotspot table and tooltip pointers into its menu (`mov ebx, n * 23; mov edx,
    table` at `table_at`, `mov ebx, n * 4; mov edx, tips` at `tips_at`, each before a copy call): the decoded table."""
    a, b = img.read(table_at, 10), img.read(tips_at, 10)
    if a[0] != 0xBB or a[5] != 0xBA or b[0] != 0xBB or b[5] != 0xBA:
        raise ValueError(f"screen table copy at {table_at:#x} not where expected in this GAME.EXE")
    nbytes, table = struct.unpack_from("<I", a, 1)[0], struct.unpack_from("<I", a, 6)[0]
    tbytes, tips = struct.unpack_from("<I", b, 1)[0], struct.unpack_from("<I", b, 6)[0]
    n = nbytes // HOTSPOT_SIZE
    if nbytes != n * HOTSPOT_SIZE or tbytes != 4 * n or not 1 <= n <= 32:
        raise ValueError(f"unexpected screen table size at {table_at:#x}")
    return decode_table(img, table, n, tips)


def fade_steps(data: bytes) -> list[list[int]]:
    vals = struct.unpack(f"<{FADE_STEPS * FADE_STEP_LEN}h", data[:FADE_STEPS * FADE_STEP_LEN * 2])
    return [list(vals[s * FADE_STEP_LEN:(s + 1) * FADE_STEP_LEN]) for s in range(FADE_STEPS)]


def help_calls(img) -> list[tuple[int, int, int]]:
    """(caller, topic, pages) for each `mov edx, pages; mov eax, topic | xor eax, eax; call <help>`."""
    out = []
    for o in img.objects:
        d = o.data
        k = d.find(b"\xE8")
        while k >= 0:
            if k + 5 <= len(d):
                target = o.base + k + 5 + struct.unpack_from("<i", d, k + 1)[0]
                if target in (HELP_AUTO, HELP_FORCED):
                    topic = pages = None
                    if k >= 5 and d[k - 5] == 0xB8:
                        topic, j = struct.unpack_from("<i", d, k - 4)[0], k - 5
                    elif k >= 2 and d[k - 2] in (0x31, 0x33) and d[k - 1] == 0xC0:
                        topic, j = 0, k - 2
                    if topic is not None and j >= 5 and d[j - 5] == 0xBA:
                        pages = struct.unpack_from("<i", d, j - 4)[0]
                    if topic is not None and pages is not None and 0 <= topic < 64 and 1 <= pages <= 16:
                        out.append((o.base + k, topic, pages))
            k = d.find(b"\xE8", k + 1)
    return out


def read_menu_tables(game_dir: Path) -> dict:
    from .monsters import _exe
    img = _exe(Path(game_dir))
    if _text(img, STRINGS["duplicates"]) != "You have duplicate definitions.":
        raise ValueError("menu strings not where expected in this GAME.EXE")
    tables = {}
    for name, (t, n, tips) in TABLES.items():
        b = decode_table(img, t, n, tips)
        for h in b:
            if h["handler"]:
                topic = help_topic(img, h["handler"])
                if topic is not None:
                    h["help_topic"] = topic
        tables[name] = {"addr": hex(t), "tooltips": hex(tips), "buttons": b}
    reserved = []
    for k in range(16):
        v = struct.unpack("<i", img.read(RESERVED + 4 * k, 4))[0]
        if v == 255:
            break
        reserved.append(v)
    pages: dict[str, int] = {}
    for _, topic, n in help_calls(img):
        pages[str(topic)] = max(pages.get(str(topic), 1), n)
    return {
        "tables": tables,
        "default_keys": {"addr": hex(DEFAULT_KEYS), "codes": list(struct.unpack("<26i", img.read(DEFAULT_KEYS, 104)))},
        "key_names": {"addr": hex(KEY_NAMES), "names": [_ptr_text(img, KEY_NAMES + 4 * k) for k in range(89)]},
        "mouse_names": {"addr": hex(MOUSE_NAMES), "names": [""] + [_ptr_text(img, MOUSE_NAMES + 4 * k) for k in range(1, 5)]},
        "reserved": {"addr": hex(RESERVED), "codes": reserved},
        "strings": {k: {"addr": hex(a), "text": _text(img, a)} for k, a in STRINGS.items()},
        "help_pages": pages,
        "childguard": childguard_strings(img),
        "sheet": sheet_tables(img, Path(game_dir)),
    }


def _imm(img, addr: int, op: int, size: int = 4) -> int:
    """The immediate of the instruction at addr whose bytes start with op (1 to 3 bytes); raises when they don't."""
    ops = op.to_bytes((op.bit_length() + 7) // 8, "big")
    code = img.read(addr, len(ops) + size)
    if code[:len(ops)] != ops:
        raise ValueError(f"sheet code at {addr:#x} is not what 6c expects")
    return int.from_bytes(code[len(ops):], "little", signed=True)


def _byte_imm(img, addr: int, disp: int) -> int:
    """The imm8 of `mov byte ptr [eax + disp], imm8` (C6 80 disp32 imm8) at addr; raises when it isn't that."""
    code = img.read(addr, 7)
    if code[:2] != b"\xC6\x80" or struct.unpack_from("<i", code, 2)[0] != disp:
        raise ValueError(f"list box code at {addr:#x} is not what 6c expects")
    return code[6]


def _list_box(img) -> dict:
    """The generic list box 0x16CFE's own hotspots (0x16E25-0x16FB2): the list, the up and down arrows and the
    slider, each with its hot key (scancodes: Enter, Up, Down; 0xFF none) and tooltip (4 pointers from 0xE834D,
    copied at 0x16FCD); the selection bar colour (0x16FDB, RGB555); the dimmed arrows 0x176F8 draws (POINT0 at the
    up arrow while the list is at the top, POINT1 at the down arrow at the bottom; names 0x176D0 / 0x176E4); the
    arrows' repeat time while held (0x174D9 / 0x5755E, ms)."""
    tips = _imm(img, 0x16FBE, 0xBA)
    bar = img.read(0x16FDB, 9)
    if bar[:7] != bytes.fromhex("66c705f2151700"):
        raise ValueError("list box bar colour not where 6c expects")
    return {
        "keys": [_byte_imm(img, 0x16E83, 0x6FC), _byte_imm(img, 0x16EE8, 0x713), _byte_imm(img, 0x16F4D, 0x72A)],
        "tooltips": [{"addr": hex(tips + 4 * k), "text": _ptr_text(img, tips + 4 * k)} for k in range(4)],
        "bar_rgb555": struct.unpack_from("<H", bar, 7)[0],
        "dim": [_text(img, _imm(img, a, 0xB8)).upper().removesuffix(".BSI") for a in (0x176D0, 0x176E4)],
        "repeat_ms": _imm(img, 0x174D9, 0x3D),
    }


def _pushed_args(img, start: int, end: int) -> list:
    """The stack arguments pushed between start and end ([ebp+8] first); `push eax` (a call's result) is None."""
    out, k = [], start
    while k < end:
        b = img.read(k, 1)[0]
        if b == 0x6A:
            out.append(struct.unpack("<b", img.read(k + 1, 1))[0]); k += 2
        elif b == 0x68:
            out.append(struct.unpack("<i", img.read(k + 1, 4))[0]); k += 5
        elif b == 0x50:
            out.append(None); k += 1
        elif b == 0xE8:   # 0x55E04 (builds the rows, register-only) sits between the pushes
            k += 5
        else:
            raise ValueError(f"unexpected byte {b:#x} at {k:#x} in the sheet list call")
    return out[::-1]


def _store_imm(img, addr: int, op: int, target: int) -> int:
    """The imm32 of `mov dword ptr [target], imm32` (C7 05) or `mov dword ptr [eax + target], imm32` (C7 80) at addr;
    raises when the instruction or its target isn't that."""
    if _imm(img, addr, op) != target:
        raise ValueError(f"sheet code at {addr:#x} does not store to {target:#x}")
    return struct.unpack("<i", img.read(addr + 6, 4))[0]


def sheet_tables(img, game_dir: Path) -> dict:
    """menus.json["sheet"]: the character sheet's table, pictures, list, strings, colours and positions."""
    from .bsa import BsaArchive
    from .bsi import parse_bsi
    from .spells import COMMAND_BAR_HOTSPOTS
    table, nbytes = _imm(img, 0x55A2B, 0xBA), _imm(img, 0x55A26, 0xBB)
    if _imm(img, 0x55A0D, 0xC705) != 0x3FB9BE:   # mov dword ptr [0x3FB9BE], count
        raise ValueError("sheet button count not where 6c expects")
    count = struct.unpack("<i", img.read(0x55A13, 4))[0]
    tips = _imm(img, 0x55A3F, 0xBA)
    if nbytes != count * HOTSPOT_SIZE or _imm(img, 0x55A3A, 0xBB) != 4 * count:
        raise ValueError("sheet table sizes not what 6c expects")
    buttons = decode_table(img, table, count, tips)
    for k, h in enumerate(buttons):
        h["tooltip_addr"] = hex(tips + 4 * k)
        if h["handler"]:
            topic = help_topic(img, h["handler"])
            if topic is not None:
                h["help_topic"] = topic
    tab = {"addr": hex(table), "tooltips": hex(tips), "count": count, "mode_flag": "0x3fc1ee", "buttons": buttons}
    adv, nor = _imm(img, 0x559BB, 0xBA), _imm(img, 0x559CC, 0xBA)
    help_ = [[t, n] for c, t, n in help_calls(img) if 0x558DC <= c < 0x55ADC]
    if len(help_) != 1:
        raise ValueError("sheet help call not found in 0x558DC")
    # the generic list box 0x16CFE: list rect in eax, edx, ebx, ecx; arrows as stack arguments (0x55A71-0x55AA8)
    args = _pushed_args(img, 0x55A71, 0x55AA8)
    lst = [_imm(img, 0x55AB7, 0xB8), _imm(img, 0x55AB2, 0xBA), _imm(img, 0x55AAD, 0xBB), _imm(img, 0x55AA8, 0xB9)]
    # data: FONT0001.FNT height, not an immediate. 0x170B6 divides the list height by [0x170C6C], the current font's
    # tallest glyph (0x13AB1, stored by 0x14DC2 when a font is selected); the list box keeps the font current on entry
    # (0x16D82) and the sheet selects none before 0x55ABC, so font 1. The exporter doesn't open the font file; the
    # real-data test checks this against FONT0001.FNT.
    font_h = 16
    # the encumbrance maximum: Str (+0x20) doubled by `add eax, eax` at 0x55CF1 (no immediate; the opcode is checked)
    if img.read(0x55CF1, 2) != b"\x01\xC0":
        raise ValueError("sheet encumbrance maximum (0x55CF1) is not what 6c expects")
    strings = {}
    for k, (kind, a) in SHEET_STRINGS.items():
        if kind == "ptr":
            t = struct.unpack("<I", img.read(a, 4))[0]
            strings[k] = {"addr": hex(a), "text_addr": hex(t), "text": _text(img, t)}
        else:
            strings[k] = {"addr": hex(a), "text": _text(img, a)}
    fmt = _text(img, SKILL_ABOVE_FORMAT)
    strings["skill_above_attr"] = {"addr": hex(SKILL_ABOVE_FORMAT), "text": fmt, "lead": "0xe8aed",
                                   "format": fmt.replace("%s", strings["skill_above_attr_lead"]["text"], 1),
                                   "names": hex(ATTR_NAMES), "governing": "0xe8b39"}
    strings["attr_names"] = {"addr": hex(ATTR_NAMES), "names": [_ptr_text(img, ATTR_NAMES + 4 * k) for k in range(8)]}
    snek = parse_bsi(BsaArchive.open(Path(game_dir) / "GAMEDATA" / "BSI.BSA").read("SNEK00.BSI"))[0].header
    return {
        "tables": {"normal": tab, "advance": tab},
        "buttons": SHEET_BUTTONS,
        "opened_by": {"addr": hex(COMMAND_BAR_HOTSPOTS[0]),
                      "rect": parse_hotspot(img.read(COMMAND_BAR_HOTSPOTS[0], HOTSPOT_SIZE))["rect"]},
        "pictures": {"normal": _text(img, nor).upper().removesuffix(".BSI"), "normal_addr": hex(nor),
                     "advance": _text(img, adv).upper().removesuffix(".BSI"), "advance_addr": hex(adv)},
        "help": help_[0],
        "list": {"rect": lst, "up": args[0:4], "down": args[4:8], "addr": "0x55abc",
                 # 0x16E1B mov [0x16BF98], 0 (after 0x16D6E set -1): row 0 starts highlighted (font 1 on RGB555 0x2110)
                 "first_selected": _store_imm(img, 0x16E1B, 0xC705, 0x16BF98),
                 **_list_box(img)},
        # the skill click 0x56F71: row = (mouse y - y0 (0x56F77 sub edx, imm8)) >> 4 (0x56F84 sar eax, imm8)
        "rows": {"y0": _imm(img, 0x56F77, 0x83EA, 1), "h": 1 << _imm(img, 0x56F84, 0xC1F8, 1),
                 "visible": (lst[3] - lst[1]) // font_h,
                 "click": "0x56f71", "scroll": "0x1712c4"},
        "strings": strings,
        "colours": {   # font numbers (1 white, 2 brown, 3 dark, 4 green)
            # skill rows (0x560DD): shown (+0x72 effective) vs the record's base +0x7A, which holds the race
            # bonus (S35: race rows not green); green = above, i.e. raised by timed or item effects
            "skill": {"below": img.read(0x560EA, 1)[0], "above": img.read(0x560FA, 1)[0],
                      "equal": img.read(0x56102, 1)[0], "selected": _imm(img, 0x172EE, 0xB8)},
            # attribute stones (0x55BE1): current +0x20 vs base +0x40
            "attribute": {"below": _imm(img, 0x55BE6, 0xB8), "above": _imm(img, 0x55C16, 0xB8),
                          "equal": _imm(img, 0x55C22, 0xB8)},
            # advance mode, after a click (0x57115): a row whose base differs from its value at open is redrawn
            # against 0 (0x57159 xor ecx, ecx), so "above": green; otherwise base vs base, "equal"
            "advance_raised": img.read(0x560FA, 1)[0],
            # the spell point / wound / encumbrance values keep the font the Luck stone left (no reset until
            # 0x55D4B sets font 1); the pool number is drawn in font 1
        },
        "values": {
            "name": [_imm(img, 0x55B99, 0xBA), _imm(img, 0x55B94, 0xBB)],          # player +0x00
            "body": [_imm(img, 0x55B8A, 0xB8), _imm(img, 0x55B85, 0xBA)],          # 0x56C8B
            # y = k x dy (0x55C2C imul ecx, [ebp-0x14], imm8) + y0 (0x55C30 add ecx, imm8); "%d" (0x88D62)
            "attributes": {"x": _imm(img, 0x55C33, 0xBE), "y0": _imm(img, 0x55C30, 0x83C1, 1),
                           "dy": _imm(img, 0x55C2C, 0x6B4DEC, 1), "addr": "0x55c2c"},
            "wounds": {"at": [_imm(img, 0x55C92, 0xBA), _imm(img, 0x55C8D, 0xBB)], "cur": "+0x66", "max": "+0x6a"},
            "spell_points": {"at": [_imm(img, 0x55CD2, 0xBA), _imm(img, 0x55CCD, 0xBB)], "cur": "word +0x60",
                             "max": "word +0x62"},
            # 0x547C5 returns the carried weight in half units; whole = w / 2, tenth 5 when odd; max = 2 x Str
            "encumbrance": {"at": [_imm(img, 0x55D3C, 0xBA), _imm(img, 0x55D37, 0xBB)], "weight": "0x547c5",
                            "half_units": True, "tenth_if_odd": img.read(0x55D05, 1)[0],
                            "max_per_str": 2,   # 0x55CF1 add eax, eax (checked above)
                            "max_addr": "0x55cf1"},
        },
        "pool": {"x": _imm(img, 0x55DAA, 0xBE), "y": _imm(img, 0x55DA5, 0xB9), "addr": "0x55dc7"},   # 0x1D5BB
        "keys": {   # Esc = the Exit button's key; F9 (scancode 0x43) closes in normal mode only (0x55DCC-0x55DF6)
            "exit": buttons[SHEET_BUTTONS["exit"]]["key"], "close": _imm(img, 0x55DD5, 0xB8), "close_modes": ["normal"],
            "close_addr": "0x55dd5", "external_close_flag": "0xedbc4"},
        "advance": {   # notes for the advance task (codes; semantics of the 50/60/70/80 limit not decoded)
            "pool": "argument + player +0x20A (0x55920), written back at close (0x55AF5)",
            "attr_click": "upper half of the stone +1, lower half -1 (0x56356); Shift x10 (0x562F0); cap 100 "
                          "(0x5636C); floor = base at open 0x3FB2A4 (0x563D8); attr_below_skill via 0x573A8",
            "wounds_at_open": "+0x6E x 0x133 / 256, then cur = max (0x5595C)",
            "spell_points_each_frame": "word +0x64 = base Int +0x44 x +0x19A / 256; cur = max (0x55D5E)",
            # 0x55E04: rows 0-2 / 3-5 / 6-11 (0x55EAA / 0x55EB9) get the [ebp-0x20] stores at 0x55EB0 / 0x55EBF /
            # 0x55EC8; the other skills 0x55FE5 mov [eax + 0x3FBD98], imm32
            "row_limits": {"primary": _imm(img, 0x55EB0, 0xC745E0), "major": _imm(img, 0x55EBF, 0xC745E0),
                           "minor": _imm(img, 0x55EC8, 0xC745E0), "other": _store_imm(img, 0x55FE5, 0xC780, 0x3FBD98),
                           "addr": "0x55eaa / 0x55fe5"},
        },
        "snek": {"name": _text(img, SNEK).upper().removesuffix(".BSI"), "addr": hex(SNEK),
                 "offset": [snek.xoffset, snek.yoffset],   # the BSI header's; unused (the drawer gets x, y below)
                 "size": [snek.width, snek.height],
                 # drawn while player +0x226 & 0x40 (0x12E47) and [0x16FFBB] (0x12E50), by 0x14E1C (ebx x, ecx y) at
                 # 0x12E80, or at 0x12EA2 when [0x16BF58] & 1 (the Full Screen View); LINE00 follows (0x12EA7)
                 "at": [_imm(img, 0x12E70, 0xBB), _imm(img, 0x12E6B, 0xB9)],
                 "at_full_view": [_imm(img, 0x12E92, 0xBB), _imm(img, 0x12E8D, 0xB9)]},
    }


def childguard_strings(img) -> dict:
    def bsi(a: int) -> str:
        return _text(img, a).upper().removesuffix(".BSI")
    return {
        "swaps": [{"match_addr": hex(m), "match": _text(img, m), "to_addr": hex(t), "to": _text(img, t), "length": n,
                   "plays": plays} for m, t, n, plays in CHILDGUARD_SWAPS],
        "blood": {"on_addr": hex(CHILDGUARD_BLOOD[0]), "on": bsi(CHILDGUARD_BLOOD[0]),
                  "off_addr": hex(CHILDGUARD_BLOOD[1]), "off": bsi(CHILDGUARD_BLOOD[1])},
        "body": {"addr": hex(CHILDGUARD_BODY), "format": _text(img, CHILDGUARD_BODY)},
        "clip_digit": {"index": 6, "on": "9", "off": "0"},
    }


def export_childguard_flats(game_dir: Path, tables: dict, flats_out: Path) -> list[str]:
    """The swap targets as drawn flats (build/levels/flats), so a level load can use them."""
    from .bsa import BsaArchive
    from .lighting import export_flats
    names = [s["to"].upper().removesuffix(".BSI") for s in tables["childguard"]["swaps"]]
    return export_flats(BsaArchive.open(Path(game_dir) / "GAMEDATA" / "BSI.BSA"), names, Path(flats_out))


def export_menus(game_dir: Path, out: Path, flats_out: Path | None = None) -> dict:
    """out/menus.json (tables), out/ui/ + images.json (art), out/fade.bin (FADE.DAT), and the Childguard flats into
    flats_out (build/levels/flats) when given. Returns the tables and images."""
    from .bsa import BsaArchive
    from .sprites import _export_images
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    tables = read_menu_tables(Path(game_dir))
    (out / "menus.json").write_text(json.dumps(tables, indent=1))
    shutil.copyfile(Path(game_dir) / FADE_FILE, out / "fade.bin")
    bsi = BsaArchive.open(Path(game_dir) / "GAMEDATA" / "BSI.BSA")
    images = _export_images(bsi, IMAGES, out / "ui", "images.json")
    if flats_out is not None:
        export_childguard_flats(Path(game_dir), tables, flats_out)
    return {"tables": tables, "images": images}


# SAVE / LOAD (code). In game 0x31A62 opens 0x32A3D(handler 0x31776, 13 hotspots, LOADSAVE.BSI, table
# 0xEDA93) with the tooltip table 0xE8719 (save) or 0xE86E5 (load); BRDR01 is the selected slot's frame (animated,
# drawn at slot - 4, sliding 400 ms from the old slot by 0x2093A), SAVE.BSI / LOAD.BSI is drawn over it every frame.
# The front end's load screen (0x31C46) is LOAD00.BSI with table 0xEDC52 (12 hotspots, tooltips 0xE8769) and the names
# under each thumbnail (0x325B9).
SAVELOAD_TABLES = {"save": (0xEDA93, 13, 0xE8719), "load": (0xEDA93, 13, 0xE86E5), "front": (0xEDC52, 12, 0xE8769)}
SAVELOAD_PICTURES = {"frame": "BRDR01", "save": "SAVE", "load": "LOAD", "body": "LOADSAVE", "front": "LOAD00"}
SAVELOAD_PTR_STRINGS = {"enter_name": 0xE874D, "network": 0xE82F5}   # pointers (0x31733 / the options bar)
SAVELOAD_STRINGS = {"bad_format": 0xD5DB2, "write_error": 0xD5D48}  # 0x10A68 arguments in 0x303FE / 0x30276
SAVELOAD_PICTURE_REFS = {"BRDR01": 0xD5E6E, "SAVE": 0xD5E79, "LOAD": 0xD5E82, "LOADSAVE": 0xD5E8B, "LOAD00": 0xD5EE9}


def read_saveload(game_dir: Path) -> dict:
    from .monsters import _exe
    img = _exe(Path(game_dir))
    for name, a in SAVELOAD_PICTURE_REFS.items():
        if _text(img, a).upper() != name + ".BSI":
            raise ValueError("save/load picture names not where expected in this GAME.EXE")
    tables = {k: {"addr": hex(t), "tooltips": hex(tips), "buttons": decode_table(img, t, n, tips)}
              for k, (t, n, tips) in SAVELOAD_TABLES.items()}
    strings = {k: {"addr": hex(a), "text": _ptr_text(img, a)} for k, a in SAVELOAD_PTR_STRINGS.items()}
    strings.update({k: {"addr": hex(a), "text": _text(img, a)} for k, a in SAVELOAD_STRINGS.items()})
    return {
        "pictures": SAVELOAD_PICTURES,
        "tables": tables,
        "slots": [b["rect"] for b in tables["save"]["buttons"][:10]],
        # code: the editor 0x16561(141, 397, name, 0x17) from 0x31714; the name centred by 0x1D5BB(name, 320, 397);
        # the front end's names at (48 + 112 i, 256 / 368) by 0x13974 (0x32786-0x32828)
        "name": {"max": 23, "origin": [141, 397], "centre": [320, 397], "front_names": {"x0": 48, "step": 112, "rows": [256, 368]}},
        "strings": strings,
        "pulse": {"picture": "BRDR01", "offset": [-4, -4], "slide_ms": 400},
    }


def export_saveload(game_dir: Path, out: Path) -> dict:
    """out/saveload.json (tables, strings) and the pictures into out/ui with saveload_images.json. Kept out of
    menus.json: build/ is shared by every branch's worktree and other branches write their own keys there."""
    from .bsa import BsaArchive
    from .sprites import _export_images
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    data = read_saveload(Path(game_dir))
    (out / "saveload.json").write_text(json.dumps(data, indent=1))
    bsi = BsaArchive.open(Path(game_dir) / "GAMEDATA" / "BSI.BSA")
    images = _export_images(bsi, list(SAVELOAD_PICTURES.values()), out / "ui", "saveload_images.json")
    return {"saveload": data, "images": images}
