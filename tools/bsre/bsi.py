"""Battlespire BSI images.

A BSI file is a list of chunks: char[4] tag + uint32 BIG-endian length + payload
(the payloads themselves are little-endian). Known tags, from Ariscop's battlespire-tools notes:
  BSIF  marker; the engine skips 8 bytes and ignores it (its length counts from the chunk start)
  IFHD  44-byte header (first byte 0x01, rest 0)
  NAME  null-terminated image name (optional)
  BHDR  26-byte image header (see Bhdr)
  HICL  128 x 16-bit colours (palette)
  HTBL  32 light-level palettes (RGB555)
  CMAP  256 x RGB, 6-bit components (another palette)
  DATA  8-bit indexed pixels, raw or per-line RLE
  END   end marker (length 0)
One file can hold several images; each starts at its BHDR and ends at its DATA.

Verified against the GOG install:
- HICL is the real palette. Pixel bytes are always even; colour = HICL[pixel >> 1].
  Each 16-bit entry is R(15-11) G(10-6) B(5-1), bit 0 unused (i.e. RGB555 shifted left 1).
- HTBL holds 32 light levels x 128 colours in plain RGB555 (the screen format):
  table 0 is black, table 31 is full brightness and equals HICL >> 1.
- CMAP does not match HICL; it is probably for the 8-bit low-colour mode. Only a fallback here.
- BHDR.u4 is the image kind: 2 = opaque texture, 3 = sprite/masked (index 0 transparent,
  whatever colour it holds), 1 = test images.
"""
from __future__ import annotations

import struct
from dataclasses import dataclass, field


@dataclass
class Bhdr:
    xoffset: int
    yoffset: int
    width: int
    height: int
    u4: int
    frames: int
    u6: int
    u7: int
    u8_11: bytes
    flags: int  # 0 = raw pixels, non-zero (4/6 seen) = line table + RLE

    @classmethod
    def parse(cls, b: bytes) -> "Bhdr":
        if len(b) != 26:
            raise ValueError(f"BHDR should be 26 bytes, got {len(b)}")
        x, y, w, h, u4, zero, frames, u6, u7 = struct.unpack_from("<5hi3h", b, 0)
        u8_11 = bytes(b[20:24])
        flags = struct.unpack_from("<h", b, 24)[0]
        return cls(x, y, w, h, u4, frames, u6, u7, u8_11, flags)


@dataclass
class BsiImage:
    name: str | None = None
    ifhd: bytes | None = None
    header: Bhdr | None = None
    hicl: bytes | None = None
    htbl: bytes | None = None
    cmap: bytes | None = None
    data: bytes | None = None
    extra: dict = field(default_factory=dict)

    def pixels(self) -> bytes:
        """Indexed pixels, width x (height * frames), one byte each."""
        h = self.header
        if h is None or self.data is None:
            raise ValueError("image has no BHDR/DATA")
        if h.flags == 0:
            need = h.width * h.height * max(h.frames, 1)
            return bytes(self.data[:need])
        return decode_rle_lines(self.data, h.width, h.height * max(h.frames, 1))

    @property
    def masked(self) -> bool:
        """True if palette index 0 is see-through (sprites, monsters, UI pieces)."""
        return self.header is not None and self.header.u4 == 3

    def palette_rgb(self, light: int | None = None) -> list[tuple[int, int, int]]:
        """256-entry RGB palette indexed by pixel byte. light=None uses HICL (full
        brightness); light=0..31 uses that HTBL light table (0 = black, 31 = full)."""
        if light is not None:
            if self.htbl is None or not 0 <= light < 32:
                raise ValueError("no such light table")
            vals = struct.unpack_from("<128H", self.htbl, light * 256)
            cols = [hicolor_to_rgb(v << 1) for v in vals]
            return [cols[i >> 1] for i in range(256)]
        if self.hicl is not None:
            cols = [hicolor_to_rgb(v) for v in struct.unpack("<128H", self.hicl)]
            return [cols[i >> 1] for i in range(256)]
        if self.cmap is not None:
            c = self.cmap
            return [(min(255, c[3 * i] * 4), min(255, c[3 * i + 1] * 4), min(255, c[3 * i + 2] * 4))
                    for i in range(256)]
        return [(i, i, i) for i in range(256)]


def hicolor_to_rgb(v: int) -> tuple[int, int, int]:
    """Battlespire 16-bit colour: R bits 15-11, G 10-6, B 5-1 (bit 0 unused)."""
    return (((v >> 11) & 0x1F) * 255 // 31, ((v >> 6) & 0x1F) * 255 // 31, ((v >> 1) & 0x1F) * 255 // 31)


def decode_rle_lines(data: bytes, width: int, lines: int) -> bytes:
    """Line table of uint32 (LE): bit 31 set = RLE line, low 31 bits = offset from DATA start.
    RLE: control byte c; if c & 0x80, repeat next byte (c & 0x7F) times, else copy c bytes."""
    out = bytearray()
    table = struct.unpack_from(f"<{lines}I", data, 0)
    for entry in table:
        rle = bool(entry & 0x80000000)
        p = entry & 0x7FFFFFFF
        if not rle:
            out += data[p:p + width]
            continue
        written = 0
        while written < width:
            c = data[p]
            p += 1
            count = c & 0x7F
            if count == 0:
                break  # guard against corrupt data looping forever
            if c & 0x80:
                out += bytes([data[p]]) * count
                p += 1
            else:
                out += data[p:p + count]
                p += count
            written += count
        if written > width:
            del out[len(out) - (written - width):]
    return bytes(out)


def parse_bsi(raw: bytes) -> list[BsiImage]:
    images: list[BsiImage] = []
    cur = BsiImage()
    name = None
    ifhd = None
    i = 0
    n = len(raw)
    while i + 8 <= n:
        tag = raw[i:i + 4].decode("ascii", "replace")
        length = struct.unpack_from(">I", raw, i + 4)[0]
        if tag == "BSIF":
            i += 8
            continue
        payload = raw[i + 8:i + 8 + length]
        i += 8 + length
        if tag == "END ":
            break
        if tag == "IFHD":
            ifhd = bytes(payload)
        elif tag == "NAME":
            name = bytes(payload).split(b"\x00", 1)[0].decode("ascii", "replace")
        elif tag == "BHDR":
            cur = BsiImage(name=name, ifhd=ifhd, header=Bhdr.parse(payload))
        elif tag == "HICL":
            cur.hicl = bytes(payload)
        elif tag == "HTBL":
            cur.htbl = bytes(payload)
        elif tag == "CMAP":
            cur.cmap = bytes(payload)
        elif tag == "DATA":
            cur.data = bytes(payload)
            images.append(cur)
            cur = BsiImage()
            name = None
        else:
            cur.extra[tag] = bytes(payload)
    return images


def to_png(img: BsiImage, path: str) -> None:
    from PIL import Image  # optional dependency
    h = img.header
    pix = img.pixels()
    im = Image.frombytes("P", (h.width, h.height * max(h.frames, 1)), pix)
    flat = [c for rgb in img.palette_rgb() for c in rgb]
    im.putpalette(flat)
    if img.masked:
        im.save(path, transparency=0)  # PNG tRNS: index 0 fully transparent
    else:
        im.save(path)
