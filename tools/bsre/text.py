"""In-level text, read from the player's own install.

- TEXT.RSC (GAME.EXE 0x3C08A): u16 index size, then {u16 id, u32 offset} entries ending with id 0xFFFF; a record
  ends at its first 0xFE; 0xFF separates random variants. Control bytes (0xF8-0xFD, 0x00) are kept: the game
  formats them per use (riddle mode 3, plaque mode 2), so the Godot side interprets them.
- FONTnnnn.FNT (0x14D48): u32 count, count x {u16 w, u16 h}, count x u32 offset, RGB555 pixels (0 transparent);
  glyph i is character 0x21 + i. Exported as an atlas PNG plus glyph rectangles.
- Books: TXT.BSA `bk??NNN.txt`, the first match for an id (0x2E30C); TEXTBK.BSI is the book page art.
- %APF / %APS: the companion's first and second names, chosen by the player's sex (EXE strings 0xD6301 ...).
Nothing is stored in the repo; everything goes to build/text.
"""
from __future__ import annotations

import json
import re
import struct
from pathlib import Path

import numpy as np

NUL = "\ue000"
BOOK_FILE = re.compile(r"^BK..(\d{3})\.TXT$", re.IGNORECASE)
NAMES = {"F": (0xD6301, 0xD6308), "M": (0xD630D, 0xD6315)}
# Message pointers (u32 -> a C string): read at conversion so no game text is typed into the port.
# The book screen's open (0x54078) copies its three hotspots (previous, next, close) and their tooltips into its menu.
BOOK_TABLE_AT = 0x540D4
BOOK_TIPS_AT = 0x540E8
# The team picture (play keys 0x40F3D: "1" held, then S P I R E): the line and sound at 0x41014 / 0x41020, the
# picture's name at 0x41034; 0x41966 draws it centred with four lines (font at 0x419DD, `mov ebx, y; mov edx, x;
# mov eax, text` from 0x419E7, 0x14 bytes apart).
EASTER_GREETING = 0x41014
EASTER_SOUND = 0x41020
EASTER_PICTURE = 0x41034
EASTER_FONT = 0x419DD
EASTER_LINES = 0x419E7
MESSAGE_POINTERS = {"empty_sack": 0xE8C81}   # code 0x4D590: an empty level object with a "sack" model (0x4D564)   # code: chosen by player+0x226 bit 3 (female)


def parse_rsc(data: bytes) -> dict[int, list[str]]:
    index_size = struct.unpack_from("<H", data, 0)[0]
    entries = [struct.unpack_from("<HI", data, 2 + 6 * i) for i in range(index_size // 6)]
    out = {}
    for (rid, off), (_, nxt) in zip(entries, entries[1:]):
        if rid == 0xFFFF:
            break
        rec = data[off:nxt]
        end = rec.find(b"\xfe")
        rec = rec[:end] if end >= 0 else rec
        # a 0x00 byte becomes U+E000: Godot strings can't hold NUL (the text code treats it as the end marker)
        out[rid] = [v.decode("latin-1").replace("\0", NUL) for v in rec.split(b"\xff")]
    return out


def font_atlas(data: bytes):
    """(RGBA PIL image, {"height", "glyphs": {char code: [x, y, w, h]}}) for one .FNT."""
    from PIL import Image
    count = struct.unpack_from("<I", data, 0)[0]
    sizes = [struct.unpack_from("<HH", data, 4 + 4 * i) for i in range(count)]
    offs = [struct.unpack_from("<I", data, 4 + 4 * count + 4 * i)[0] for i in range(count)]
    real = [i for i in range(count) if offs[i] + sizes[i][0] * sizes[i][1] * 2 <= len(data) and sizes[i][0] * sizes[i][1] > 1]
    height = max((sizes[i][1] for i in real), default=1)
    width = sum(sizes[i][0] + 1 for i in real) or 1
    atlas = np.zeros((height, width, 4), np.uint8)
    glyphs = {}
    x = 0
    for i in real:
        w, h = sizes[i]
        px = np.frombuffer(data, "<u2", w * h, offs[i]).reshape(h, w).astype(np.uint32)
        rgba = np.zeros((h, w, 4), np.uint8)
        rgba[..., 0] = ((px >> 10) & 31) * 255 // 31
        rgba[..., 1] = ((px >> 5) & 31) * 255 // 31
        rgba[..., 2] = (px & 31) * 255 // 31
        rgba[..., 3] = np.where(px != 0, 255, 0)
        atlas[:h, x:x + w] = rgba
        glyphs[str(0x21 + i)] = [x, 0, w, h]
        x += w + 1
    return Image.fromarray(atlas, "RGBA"), {"height": height, "glyphs": glyphs}


def exe_messages(img) -> dict[str, str]:
    """The MESSAGE_POINTERS strings: each pointer's u32 target, read up to its NUL."""
    out = {}
    for key, ptr in MESSAGE_POINTERS.items():
        target = int.from_bytes(img.read(ptr, 4), "little")
        out[key] = img.read(target, 256).split(b"\0")[0].decode("latin-1")
    return out


def book_screen(img) -> dict:
    from .menus import copied_table
    hs = [{"rect": h["rect"], "tooltip": h["tooltip"]} for h in copied_table(img, BOOK_TABLE_AT, BOOK_TIPS_AT)]
    if len(hs) != 3:
        raise ValueError("book screen table not where expected in this GAME.EXE")
    return {"hotspots": hs}


def _imm(img, at: int, op: int) -> int:
    b = img.read(at, 5)
    if b[0] != op:
        raise ValueError(f"team picture code at {at:#x} not where expected in this GAME.EXE")
    return struct.unpack_from("<I", b, 1)[0]


def _cstr(img, addr: int) -> str:
    raw = img.read(addr, 64)
    if b"\0" not in raw:
        raise ValueError("string not terminated")
    return raw.split(b"\0", 1)[0].decode("latin-1")


def team_picture(img) -> dict:
    greeting = _cstr(img, struct.unpack("<I", img.read(_imm(img, EASTER_GREETING, 0xA1), 4))[0])
    pic = _cstr(img, _imm(img, EASTER_PICTURE, 0xB8))
    if not pic.lower().endswith(".bsi"):
        raise ValueError(f"unexpected team picture name {pic!r}")
    lines = []
    for k in range(4):
        at = EASTER_LINES + 0x14 * k
        lines.append({"text": _cstr(img, _imm(img, at + 10, 0xB8)), "x": _imm(img, at + 5, 0xBA), "y": _imm(img, at, 0xBB)})
    return {"greeting": greeting, "sound": _imm(img, EASTER_SOUND, 0xB8), "picture": pic[:-4].upper(),
            "font": _imm(img, EASTER_FONT, 0xB8), "lines": lines}


def export_text(game_dir: Path, out: Path) -> dict:
    from .bsa import BsaArchive
    from .monsters import _exe
    from .sprites import _export_images
    gd = Path(game_dir) / "GAMEDATA"
    out = Path(out)
    (out / "fonts").mkdir(parents=True, exist_ok=True)
    (out / "books").mkdir(parents=True, exist_ok=True)
    rsc = parse_rsc((gd / "TEXT.RSC").read_bytes())
    (out / "rsc.json").write_text(json.dumps({str(k): v for k, v in rsc.items()}))
    fonts = {}
    for n in range(1, 11):
        p = gd / f"FONT{n:04d}.FNT"
        if not p.exists():
            continue
        img, meta = font_atlas(p.read_bytes())
        img.save(out / "fonts" / f"FONT{n:04d}.png")
        fonts[str(n)] = meta
    (out / "fonts.json").write_text(json.dumps(fonts))
    txt = BsaArchive.open(gd / "TXT.BSA")
    books = {}
    for e in txt.entries:
        m = BOOK_FILE.match(e.name)
        if m and int(m.group(1)) not in books:
            books[int(m.group(1))] = e.name.upper()
            (out / "books" / f"{int(m.group(1))}.txt").write_bytes(txt.read(e))
    (out / "books.json").write_text(json.dumps(sorted(books)))
    img = _exe(Path(game_dir))
    names = {"companion": {sex: [img.read(a, 16).split(b"\0")[0].decode("latin-1") for a in addrs]
                           for sex, addrs in NAMES.items()},
             "messages": exe_messages(img)}
    (out / "names.json").write_text(json.dumps(names))
    _export_images(BsaArchive.open(gd / "BSI.BSA"), ["TEXTBK"], out, "textbk.json")
    book = book_screen(img)
    (out / "book.json").write_text(json.dumps(book))
    egg = team_picture(img)
    (out / "team.json").write_text(json.dumps(egg))
    _export_images(BsaArchive.open(gd / "BSI.BSA"), [egg["picture"]], out, "team_images.json")
    return {"rsc": rsc, "fonts": fonts, "books": sorted(books), "names": names, "book": book, "team": egg}
