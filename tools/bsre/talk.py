"""Conversation scripts, read from the player's own install.

TXT.BSA holds, per talk code (e.g. a two-letter creature code + a digit):
- a talk table `<code>M.TXT` / `<code>F.TXT` (player sex) or `<code>B.TXT` (both): a spreadsheet export with a
  `talkcheck` block (flag expression -> opening saycode), a `talktable` block (First, Second, Third, Fourth +) and a
  `random` block (`NN-MM` ranges, `00` = 100)
- a lines file `<code>T.TXT`: row 0 names the speaker, then
  `Saycode | NPC SAY | Replycode | CHECK1-3 | PC REPLY | GoTo | ACTION | SET1-3`.
Tabs separate fields; byte 0x92 is an apostrophe (code, 0x584C6). Loose `*.txt` files in GAMEDATA sit next to
the archive (port: they override it). GAME.EXE tables: creature codes (pointer table 0xF1C86), per-level
default talk codes (0xF1CC6: 5 x {creature type, code[4]} per level), the item-flag rules (0xF185C: 26 x
0x29 bytes), the three engine flag names set at every conversation start (0xD6C20 / 0xD6C27 / 0xD6C30, used by
0x5AE82: the two sex flags, then one forced to 0), and the waiting talker's greetings (0x487B5: `mov edx, n` at
0x488D4 picks rand(0..n), `push [eax + table]` at 0x488E3 reads the pointer table 0xE82D1; each a "%s" format given
the creature's name, shown on the message line). The rows are exported as they are; the Godot engine interprets them like GAME.EXE.
"""
from __future__ import annotations

import json
import re
import struct
from pathlib import Path

CODE_TABLE = 0xF1C86
DEFAULTS_TABLE = 0xF1CC6
RULES_TABLE = 0xF185C
ENGINE_FLAGS = 0xD6C20      # "PCMale\0PCFemale\0" then the name 0x5AF6F forces to 0
GREET_PICK = 0x488D4        # mov edx, n (the highest greeting index for rand(0, n))
GREET_PUSH = 0x488E3        # push dword ptr [eax + table]
# The screen's open (0x58043) copies its 4 hotspots (0xF1800: the reply area, the history arrows, Exit) and their
# tooltip pointers (0xE8495) into its menu; the reply area's slot is reset from 0xE8489 there (0x5808E), and the draw
# (0x5922C) sets it from 0xE8491 and Exit's from 0xE848D once the talk is at END (0x59243 / 0x5924D).
SCREEN_TABLE_AT = 0x5812D
SCREEN_TIPS_AT = 0x58141
SCREEN_TIP_LOADS = {"reply": 0x5808E, "done": 0x59243, "exit": 0x5924D}
RULE_SIZE = 0x29
RULES = 26
LEVEL_SLOTS = 8
SCRIPT_FILE = re.compile(r"^([A-Z]{2}\d)([MFBT])\.TXT$", re.IGNORECASE)
RANGE = re.compile(r"^(\d\d)-(\d\d)$")
GOTO_MORE = re.compile(r"^\d\d-\d\d:")


def _rows(raw: bytes) -> list[list[str]]:
    """Tab-separated rows. A GoTo cell of several `NN-MM: code` ranges spans lines of the file (SK2A1D, SK3A1D):
    a line starting with a range continues the row above's last field, and its other fields follow that one.
    GAME.EXE reads the file as one text and its roll (0x59CB6-0x59D31) walks every range past the line breaks."""
    text = raw.replace(b"\x92", b"'").decode("latin-1")
    rows: list[list[str]] = []
    for line in text.replace("\r\n", "\n").split("\n"):
        fields = line.split("\t")
        if rows and GOTO_MORE.match(fields[0]):
            rows[-1][-1] += "\n" + fields[0]
            rows[-1].extend(fields[1:])
        else:
            rows.append(fields)
    return rows


def _col(row: list[str], i: int) -> str:
    return row[i].strip() if i < len(row) else ""


def parse_table(raw: bytes) -> dict:
    """A talk table's three blocks (rows kept as written; expressions are evaluated in the game)."""
    out = {"talkcheck": [], "talktable": [], "random": []}
    block = ""
    for row in _rows(raw):
        key = _col(row, 1).lower()
        if key in ("talkcheck", "talktable"):
            block = key
            continue
        if key == "random":
            block = "random"
            continue
        code = _col(row, 2)
        if block == "talkcheck" and code:
            out["talkcheck"].append([_col(row, 1), code])
        elif block == "talktable" and code and key.split(" ")[0] in ("first", "second", "third", "fourth"):
            out["talktable"].append(code)
        elif block == "random" and code:
            m = RANGE.match(_col(row, 1))
            if m:
                lo, hi = int(m.group(1)), int(m.group(2))
                out["random"].append([lo, hi or 100, code])
    return out


def parse_lines(raw: bytes) -> dict:
    """A lines file: the speaker's name (row 0's first field) and every row after the column header."""
    rows = _rows(raw)
    name = next((c.strip() for c in rows[0] if c.strip()), "") if rows else ""
    lines = []
    started = False
    for row in rows[1:]:
        if not started:
            started = _col(row, 1).lower() == "saycode"
            continue
        cells = [_col(row, i) for i in range(1, 13)]
        if not any(cells):
            continue
        lines.append({"say": cells[0], "text": cells[1], "reply": cells[2], "checks": cells[3:6],
                      "pc": cells[6], "goto": cells[7], "action": cells[8], "set1": cells[9]})
    return {"name": name, "lines": lines}


def read_script_files(archive: dict[str, bytes], gamedata: Path) -> dict[str, bytes]:
    """Script files by upper-case name: the archive's, with loose GAMEDATA *.txt files overriding."""
    files = {k.upper(): v for k, v in archive.items() if SCRIPT_FILE.match(k)}
    for p in Path(gamedata).iterdir():
        if SCRIPT_FILE.match(p.name):
            files[p.name.upper()] = p.read_bytes()
    return files


def scripts_from(files: dict[str, bytes]) -> dict:
    out = {}
    for name in sorted(files):
        code, kind = SCRIPT_FILE.match(name).groups()
        code = code.upper()
        s = out.setdefault(code, {"name": "", "tables": {}, "lines": []})
        if kind.upper() == "T":
            s.update(parse_lines(files[name]))
        else:
            s["tables"][kind.upper()] = parse_table(files[name])
    # code: the game needs both a table and a lines file, or the conversation doesn't open
    return {k: v for k, v in out.items() if v["tables"] and v["lines"]}


def read_codes(img) -> dict:
    ptrs = struct.unpack("<16I", img.read(CODE_TABLE, 64))
    creature_codes = [img.read(p, 4).split(b"\0")[0].decode("ascii") for p in ptrs]
    raw = img.read(DEFAULTS_TABLE, 25 * LEVEL_SLOTS)
    defaults = {}
    for lvl in range(LEVEL_SLOTS):
        per = {}
        for i in range(5):
            o = lvl * 25 + i * 5
            code = raw[o + 1:o + 5].split(b"\0")[0].decode("ascii")
            if code:
                per.setdefault(str(raw[o]), code)   # the first entry for a creature type wins (assumed)
        if per:
            defaults[str(lvl + 1)] = per
    return {"creature_codes": creature_codes, "level_defaults": defaults}


def read_engine_flags(img) -> dict:
    raw = img.read(ENGINE_FLAGS, 32)
    names = raw.split(b"\0")
    if len(names) < 3 or names[0] != b"PCMale" or names[1] != b"PCFemale" or not names[2]:
        raise ValueError("conversation engine flag names not where expected in this GAME.EXE")
    return {"male": names[0].decode("ascii"), "female": names[1].decode("ascii"),
            "reset": [names[2].decode("latin-1")]}


def read_greetings(img) -> list[str]:
    """The waiting talker's greetings (0x487B5): one picked at random, the creature's name for its %s."""
    pick, push = img.read(GREET_PICK, 5), img.read(GREET_PUSH, 6)
    if pick[0] != 0xBA or push[:2] != b"\xff\xb0":
        raise ValueError("talker greeting code not where expected in this GAME.EXE")
    n = struct.unpack_from("<I", pick, 1)[0] + 1
    table = struct.unpack_from("<I", push, 2)[0]
    if not 1 <= n <= 16:
        raise ValueError(f"unexpected greeting count {n}")
    out = []
    for ptr in struct.unpack(f"<{n}I", img.read(table, 4 * n)):
        raw = img.read(ptr, 160)
        if b"\0" not in raw:
            raise ValueError("greeting not terminated")
        line = raw.split(b"\0", 1)[0].decode("latin-1")
        if line.count("%s") != 1 or "%" in line.replace("%s", ""):
            raise ValueError(f"unexpected greeting format {line!r}")
        out.append(line)
    return out


def read_screen(img) -> dict:
    """The conversation screen's hotspots (rect, hot key, tooltip) and the tooltip lines its code switches to."""
    from .menus import copied_table
    hotspots = [{"rect": h["rect"], "key": h["key"], "tooltip": h["tooltip"]}
                for h in copied_table(img, SCREEN_TABLE_AT, SCREEN_TIPS_AT)]
    if len(hotspots) != 4:
        raise ValueError("conversation screen table not where expected in this GAME.EXE")
    tips = {}
    for k, at in SCREEN_TIP_LOADS.items():
        op = img.read(at, 5)
        if op[0] != 0xA1:
            raise ValueError("conversation tooltip loads not where expected in this GAME.EXE")
        ptr = struct.unpack("<I", img.read(struct.unpack_from("<I", op, 1)[0], 4))[0]
        tips[k] = img.read(ptr, 160).split(b"\0", 1)[0].decode("latin-1")
    return {"hotspots": hotspots, "tips": tips}


def read_rules(img) -> list[dict]:
    raw = img.read(RULES_TABLE, RULE_SIZE * RULES)
    out = []
    for i in range(RULES):
        e = raw[i * RULE_SIZE:(i + 1) * RULE_SIZE]
        t1, id1, t2, id2 = struct.unpack_from("<4i", e)
        out.append({"name": e[0x10:0x28].split(b"\0")[0].decode("latin-1"),
                    "checks": [[t1, id1], [t2, id2]], "negate": bool(e[0x28])})
    return out


def export_talk_data(game_dir: Path, out: Path) -> dict:
    """Write out/scripts.json, rules.json, codes.json; returns the three as a dict."""
    from .bsa import BsaArchive
    from .monsters import _exe
    gd = Path(game_dir) / "GAMEDATA"
    txt = BsaArchive.open(gd / "TXT.BSA")
    files = read_script_files({e.name: txt.read(e) for e in txt.entries if SCRIPT_FILE.match(e.name)}, gd)
    img = _exe(Path(game_dir))
    codes = read_codes(img)
    codes["engine_flags"] = read_engine_flags(img)
    codes["greetings"] = read_greetings(img)
    codes["screen"] = read_screen(img)
    data = {"scripts": scripts_from(files), "rules": read_rules(img), "codes": codes}
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    for k, v in data.items():
        (out / f"{k}.json").write_text(json.dumps(v))
    return data
