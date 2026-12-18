"""The automap, read from the player's install ( section 2; nothing stored in the repo).

- Table 0xF1083 (code 0x57ECF walks it): 29 records of 0x42 bytes: char bs6[13], char bsi[13], then i32 world
  x0, z0, x1, z1 (+0x1A), screen sx0, sy0, sx1, sy1 (+0x2A), offset ox, oy (+0x3A).
- The L2 split (0x57ECF): on l3.bs6 (string 0xD6A3B), player y (obj+0x0B) > 700.0 takes the next record (MAP001),
  else the first (MAP002).
- The draw (0x577B7): every map pixel whose byte is non-zero is written as HICL[pix >> 1] >> 1, the screen's
  RGB555 at full brightness (the same colour as the BSI's palette; no darkening). Byte 0 is skipped, so it is
  exported as transparent. MAP030 is the parchment background (opaque).
- The single hotspot (count 1, table 0xF106C, tooltip pointer 0xE82B9): Exit, handler 0x57A95.
"""
from __future__ import annotations

import json
import struct
from pathlib import Path

from .spells import HOTSPOT_SIZE, _ptr_text, parse_hotspot

TABLE, COUNT, RECORD_SIZE = 0xF1083, 29, 0x42
EXIT_TABLE, EXIT_TIPS = 0xF106C, 0xE82B9
SPLIT = {"bs6": "l3.bs6", "y": 700.0}   # code 0x57ECF: the string 0xD6A3B and the float 0x442F0000
BACKGROUND = "MAP030"


def _cstr(b: bytes) -> str:
    return b.split(b"\0", 1)[0].decode("latin-1")


def decode_record(rec: bytes) -> dict:
    v = struct.unpack_from("<10i", rec, 0x1A)
    bsi = _cstr(rec[13:26])
    return {"bs6": _cstr(rec[0:13]).lower(), "bsi": bsi.upper().removesuffix(".BSI"), "world": list(v[0:4]),
            "screen": list(v[4:8]), "offset": list(v[8:10])}


def read_table(img) -> list[dict]:
    out = [decode_record(img.read(TABLE + k * RECORD_SIZE, RECORD_SIZE)) for k in range(COUNT)]
    if out[0]["bs6"] != "l1.bs6" or out[0]["bsi"] != "MAP000":
        raise ValueError("automap table not where expected in this GAME.EXE")
    return out


def read_exit(img) -> dict:
    h = parse_hotspot(img.read(EXIT_TABLE, HOTSPOT_SIZE))
    tip = struct.unpack("<I", img.read(EXIT_TIPS, 4))[0]
    return {"rect": h["rect"], "key": h["key"], "flags": h["flags"], "handler": h["handler"],
            "addr": hex(EXIT_TABLE), "tooltip_addr": hex(tip), "tooltip": _ptr_text(img, EXIT_TIPS)}


def map_png(img, path: Path) -> None:
    """One map BSI as a 640 x 480 RGBA PNG: byte 0 transparent, every other byte the colour 0x577B7 writes. A smaller
    map (MAP020: 536 x 351 at offset (54, 61)) is placed at its BSI offset. The original's loop reads every map with
    a 640-byte stride and no offset, which would shear that one (assumed: an original bug; no capture yet), so
    placing it is a bug fix."""
    from PIL import Image
    pix, pal = img.pixels(), img.palette_rgb()
    w, h = img.header.width, img.header.height
    rgba = bytearray(w * h * 4)
    for i in range(w * h):
        p = pix[i]
        if p:
            r, g, b = pal[p]
            rgba[4 * i:4 * i + 4] = bytes((r, g, b, 255))
    page = Image.new("RGBA", (640, 480), (0, 0, 0, 0))
    page.paste(Image.frombytes("RGBA", (w, h), bytes(rgba)), (img.header.xoffset, img.header.yoffset))
    page.save(path)


def export_automap(game_dir: Path, out: Path) -> dict:
    """out/automap.json and out/MAPnnn.png for every map the table names plus MAP030 (640 x 480). Returns the json."""
    from PIL import Image
    from .bsa import BsaArchive
    from .bsi import parse_bsi
    from .monsters import _exe
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    exe = _exe(Path(game_dir))
    meta = {"maps": read_table(exe), "background": BACKGROUND, "exit": read_exit(exe), "split": dict(SPLIT),
            "table": hex(TABLE)}
    bsa = BsaArchive.open(Path(game_dir) / "GAMEDATA" / "BSI.BSA")
    names = sorted({r["bsi"] for r in meta["maps"]}) + [BACKGROUND]   # MAP007 is not in the install (L7 and L8 share MAP008)
    for name in names:
        im = parse_bsi(bsa.read(name + ".BSI"))[0]
        if name == BACKGROUND:
            pix, pal = im.pixels(), im.palette_rgb()
            p = Image.frombytes("P", (im.header.width, im.header.height), pix[:im.header.width * im.header.height])
            p.putpalette([c for rgb in pal for c in rgb])
            p.convert("RGBA").save(out / f"{name}.png")
        else:
            map_png(im, out / f"{name}.png")
    (out / "automap.json").write_text(json.dumps(meta, indent=1))
    return meta
