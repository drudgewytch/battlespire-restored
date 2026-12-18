"""Which image a model face uses (rule found in GAME.EXE).

Each .3D face carries a 32-bit code (plane-header bytes 2-5). Codes whose top 16 bits are 0xFFF0 or
above are flat colours (low 16 bits = colour). Every other code is a BSI file name packed in base 40:
up to six digits, most significant first, alphabet "0-9 a-z ~ _ # %", digit 39 ends the name. The game
then loads the first file matching "<name>*.BSI".
"""
from __future__ import annotations

import struct
from dataclasses import dataclass
from pathlib import Path
from typing import Sequence

from .bsi import hicolor_to_rgb, parse_bsi

ALPHABET = "0123456789abcdefghijklmnopqrstuvwxyz~_#%"
END = 39
FLAT_FROM = 0xFFF00000


@dataclass(frozen=True)
class TextureRef:
    bsi: str        # file name without extension, upper case (e.g. "WALL35")
    frame: int      # frame to show when not animated (0)
    inferred: bool  # True only for guesses not backed by the game's rule (none at present)


def plane_code(plane) -> int:
    """The 32-bit texture code of a b3d.Plane: u16 `texture` + the next u16 as the high half."""
    return plane.texture | (struct.unpack_from("<H", plane.unk2, 0)[0] << 16)


def decode_name(code: int) -> str:
    out, div = "", 40 ** 5
    for _ in range(6):
        digit = code // div
        if digit == END or digit >= len(ALPHABET):
            break
        out += ALPHABET[digit]
        code %= div
        div //= 40
    return out


def encode_name(name: str) -> int:
    """Inverse of decode_name (for tests and tools): pad with the end digit."""
    digits = [ALPHABET.index(c) for c in name.lower()[:6]] + [END] * (6 - min(len(name), 6))
    code = 0
    for d in digits:
        code = code * 40 + d
    return code


def flat_colour(code: int) -> tuple[int, int, int] | None:
    """RGB for flat-colour codes (low 16 bits in the game's hi-colour layout), else None."""
    if code < FLAT_FROM:
        return None
    return hicolor_to_rgb(code & 0xFFFF)


_index: dict[int, tuple[Sequence[str], dict[str, str]]] = {}


def resolve(code: int, names: Sequence[str]) -> TextureRef | None:
    """BSI for a texture code, given the archive's file names in archive order.
    The exact name wins; otherwise the first name starting with the decoded prefix."""
    if code >= FLAT_FROM:
        return None
    prefix = decode_name(code).upper()
    if not prefix:
        return None
    key = id(names)
    if key not in _index or _index[key][0] is not names:
        _index[key] = (names, {})
    memo = _index[key][1]
    if prefix not in memo:
        stems = [n.upper().removesuffix(".BSI") for n in names if n.upper().endswith(".BSI")]
        memo[prefix] = prefix if prefix in stems else next((s for s in stems if s.startswith(prefix)), "")
    stem = memo[prefix]
    return TextureRef(stem, 0, False) if stem else None


def write_shading(out_dir: Path, name: str, img, pix: bytes, w: int, h: int, frames: int) -> None:
    """For the original's shading: <name>.idx.png (palette indexes, all frames stacked), <name>.lut.png (the
    image's own 32 light rows x 128 colours; index = pixel >> 1) and <name>.shade.json (frames, frame ms,
    masked, blend table)."""
    import json
    from PIL import Image
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    Image.frombytes("L", (w, h * frames), pix[:w * h * frames]).save(out_dir / f"{name}.idx.png")
    lut = Image.new("RGB", (128, 32))
    for row in range(32):
        try:
            pal = img.palette_rgb(row)
        except ValueError:   # no light tables: scale the full palette (assumed)
            pal = [tuple(v * row // 31 for v in c) for c in img.palette_rgb()]
        for k in range(128):
            lut.putpixel((k, row), pal[2 * k])
    lut.save(out_dir / f"{name}.lut.png")
    (out_dir / f"{name}.shade.json").write_text(json.dumps(
        {"frames": frames, "frame_ms": img.header.u6, "width": w, "height": h, "masked": bool(img.masked),
         "blend": img.header.u7}))


class TextureCache:
    """Writes one PNG per (BSI, frame) into out_dir and remembers sizes."""

    def __init__(self, bsi_archive, out_dir: Path) -> None:
        self.archive = bsi_archive
        self.out_dir = Path(out_dir)
        self.names = [e.name.upper() for e in bsi_archive.entries]
        self._done: dict[TextureRef, tuple[str, int, int, bool] | None] = {}
        self._shaded: set[str] = set()

    def png_for(self, ref: TextureRef) -> tuple[str, int, int, bool] | None:
        """(uri relative to the out_dir's parent, width, height, masked), or None if undecodable."""
        if ref not in self._done:
            self._done[ref] = self._write(ref)
        return self._done[ref]

    def _write_shading(self, name, img, pix, w, h, frames) -> None:
        if (self.out_dir / f"{name}.shade.json").exists() and name in self._shaded:
            return
        self._shaded.add(name)
        write_shading(self.out_dir, name, img, pix, w, h, frames)

    def _write(self, ref: TextureRef) -> tuple[str, int, int, bool] | None:
        from PIL import Image
        try:
            img = parse_bsi(self.archive.read(ref.bsi + ".BSI"))[0]
            pix = img.pixels()
        except Exception:
            return None
        w, h = img.header.width, img.header.height
        frames = max(img.header.frames, 1)
        frame = min(ref.frame, frames - 1)
        data = pix[frame * w * h:(frame + 1) * w * h]
        im = Image.frombytes("P", (w, h), data)
        pal = img.palette_rgb()
        if img.masked:
            # index 0 is see-through; drop its key colour (blue/green) so filtering or mipmaps
            # can't bleed it into the visible edges
            pal = [(0, 0, 0)] + pal[1:]
        im.putpalette([c for rgb in pal for c in rgb])
        self.out_dir.mkdir(parents=True, exist_ok=True)
        self._write_shading(ref.bsi, img, pix, w, h, frames)
        fname = f"{ref.bsi}_{frame}.png"
        if img.masked:
            im.save(self.out_dir / fname, transparency=0)
        else:
            im.save(self.out_dir / fname)
        return f"{self.out_dir.name}/{fname}", w, h, img.masked
