"""Autodesk FLC animations (the talking heads in FLC.BSA: 640x480, 8-bit).

Chunks used by the game's clips: COLOR_256 (4), COLOR_64 (11), BYTE_RUN (15), DELTA_FLC (7), DELTA_FLI (12),
BLACK (13), FLI_COPY (16); PSTAMP (18) and others are skipped. The header speed is milliseconds per frame.
Export writes the first frame whole and each later frame as the rectangle that changed (most of a talking
head is still), so the clips stay small; a palette change writes the whole frame.
"""
from __future__ import annotations

import json
import struct
from pathlib import Path

import numpy as np

FRAME = 0xF1FA


def _palette_chunk(body: bytes, pal: np.ndarray, shift: int) -> None:
    packets = struct.unpack_from("<H", body, 0)[0]
    o, idx = 2, 0
    for _ in range(packets):
        idx += body[o]
        count = body[o + 1] or 256
        o += 2
        rgb = np.frombuffer(body, np.uint8, count * 3, o).reshape(count, 3).astype(np.uint16) << shift
        pal[idx:idx + count] = np.minimum(rgb, 255)
        idx += count
        o += count * 3


def _byte_run(body: bytes, img: np.ndarray) -> None:
    h, w = img.shape
    o = 0
    for y in range(h):
        o += 1                     # packet count: unreliable, ignored (as players do)
        x = 0
        while x < w:
            n = struct.unpack_from("b", body, o)[0]
            o += 1
            if n > 0:
                img[y, x:x + n] = body[o]
                o += 1
                x += n
            else:
                n = -n
                img[y, x:x + n] = np.frombuffer(body, np.uint8, n, o)
                o += n
                x += n


def _delta_flc(body: bytes, img: np.ndarray) -> None:
    h, w = img.shape
    lines = struct.unpack_from("<H", body, 0)[0]
    o, y = 2, 0
    for _ in range(lines):
        while True:
            word = struct.unpack_from("<H", body, o)[0]
            o += 2
            top = word & 0xC000
            if top == 0xC000:
                y += 0x10000 - word            # skip lines
            elif top == 0x8000:
                img[y, w - 1] = word & 0xFF    # last pixel of the line
            else:
                packets = word
                break
        x = 0
        for _ in range(packets):
            x += body[o]
            n = struct.unpack_from("b", body, o + 1)[0]
            o += 2
            if n > 0:
                img[y, x:x + 2 * n] = np.frombuffer(body, np.uint8, 2 * n, o)
                o += 2 * n
                x += 2 * n
            else:
                n = -n
                img[y, x:x + 2 * n] = np.tile(np.frombuffer(body, np.uint8, 2, o), n)
                o += 2
                x += 2 * n
        y += 1


def _delta_fli(body: bytes, img: np.ndarray) -> None:
    y, lines = struct.unpack_from("<HH", body, 0)
    o = 4
    for _ in range(lines):
        packets = body[o]
        o += 1
        x = 0
        for _ in range(packets):
            x += body[o]
            n = struct.unpack_from("b", body, o + 1)[0]
            o += 2
            if n > 0:
                img[y, x:x + n] = np.frombuffer(body, np.uint8, n, o)
                o += n
                x += n
            else:
                img[y, x:x - n] = body[o]
                o += 1
                x -= n
        y += 1


def decode_flc(data: bytes) -> dict:
    """{"speed_ms", "width", "height", "frames": [(indices HxW uint8, palette 256x3 uint8)]}."""
    size, magic, frames, w, h, depth, flags, speed = struct.unpack_from("<IHHHHHHI", data, 0)
    if magic not in (0xAF12, 0xAF11):
        raise ValueError("not an FLC/FLI file")
    if magic == 0xAF11:
        speed = speed * 1000 // 70        # FLI: 1/70 s units
    img = np.zeros((h, w), np.uint8)
    pal = np.zeros((256, 3), np.uint8)
    out = []
    o = 128
    while len(out) < frames and o + 6 <= len(data):
        csize, ctype = struct.unpack_from("<IH", data, o)
        if csize < 6:
            break
        if ctype == FRAME:
            chunks = struct.unpack_from("<H", data, o + 6)[0]
            s = o + 16
            for _ in range(chunks):
                ssize, stype = struct.unpack_from("<IH", data, s)
                body = data[s + 6:s + ssize]
                if stype == 4:
                    _palette_chunk(body, pal, 0)
                elif stype == 11:
                    _palette_chunk(body, pal, 2)
                elif stype == 15:
                    _byte_run(body, img)
                elif stype == 7:
                    _delta_flc(body, img)
                elif stype == 12:
                    _delta_fli(body, img)
                elif stype == 13:
                    img[:] = 0
                elif stype == 16:
                    img[:] = np.frombuffer(body, np.uint8, w * h).reshape(h, w)
                s += ssize
            out.append((img.copy(), pal.copy()))
        o += csize
    return {"speed_ms": speed, "width": w, "height": h, "frames": out}


def _png(indices: np.ndarray, pal: np.ndarray, path: Path) -> None:
    from PIL import Image
    im = Image.fromarray(indices, "P")
    im.putpalette(pal.astype(np.uint8).tobytes())
    im.save(path)   # zlib's default level: optimize=True made the clips 2x slower to write for 0.7% smaller files


def export_clip(data: bytes, out: Path) -> dict:
    """out/0.png (whole first frame), out/<n>.png (the rectangle that changed), out/clip.json:
    {"speed_ms", "frames": [[x, y, w, h]]} (w = 0: no change)."""
    clip = decode_flc(data)
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    rects = []
    prev = None
    for n, (img, pal) in enumerate(clip["frames"]):
        if prev is None or not np.array_equal(pal, prev[1]):
            _png(img, pal, out / f"{n}.png")
            rects.append([0, 0, img.shape[1], img.shape[0]])
        else:
            ys, xs = np.nonzero(img != prev[0])
            if len(xs) == 0:
                rects.append([0, 0, 0, 0])
            else:
                x0, x1, y0, y1 = int(xs.min()), int(xs.max()) + 1, int(ys.min()), int(ys.max()) + 1
                _png(img[y0:y1, x0:x1], pal, out / f"{n}.png")
                rects.append([x0, y0, x1 - x0, y1 - y0])
        prev = (img, pal)
    meta = {"speed_ms": clip["speed_ms"], "frames": rects}
    (out / "clip.json").write_text(json.dumps(meta))
    return meta


def export_talk_clips(game_dir: Path, out: Path) -> list[str]:
    """Every FLC in FLC.BSA into out/<CLIP>/; returns the clip names."""
    from .bsa import BsaArchive
    arc = BsaArchive.open(Path(game_dir) / "GAMEDATA" / "FLC.BSA")
    names = []
    for e in arc.entries:
        if e.name.upper().endswith(".FLC"):
            clip = e.name.upper()[:-4]
            export_clip(arc.read(e), Path(out) / clip)
            names.append(clip)
    (Path(out) / "clips.json").write_text(json.dumps(sorted(names)))
    return names
