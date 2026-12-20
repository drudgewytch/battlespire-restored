"""Smacker video (.SMK, RAD Game Tools; SMK2 and SMK4): the intro/cut-scene videos on the CD image's /VIDEOS/.

Format (https://wiki.multimedia.cx/index.php/Smacker; bit details checked against ffmpeg's decoder behaviour):
  header, 104 bytes LE: "SMK2"/"SMK4", width, height, frames, frame rate (>0 ms per frame, <0 units of
    1/100000 s, 0 = 10 fps), flags (1 ring frame, 2 Y-interlaced, 4 Y-doubled), audio sizes[7], trees size,
    4 tree allocation sizes, audio rates[7] (bit 31 Huffman-DPCM, 30 present, 29 16-bit, 28 stereo,
    27-26 Bink audio, 23-0 rate), dummy
  frame sizes (u32 per frame, +1 entry with a ring frame; the low 2 bits are flags), frame types (u8: bit 0
    palette, bits 1-7 audio tracks 0-6), the four video Huffman trees (MMAP, MCLR, FULL, TYPE), frames.
  A frame: [palette chunk: size byte * 4 bytes] [per audio track: u32 size incl. itself + data] [video bits].
Bit streams are read from the least significant bit of each byte. Video: 4x4 blocks left-to-right,
top-to-bottom; a TYPE code gives the kind (bits 0-1: mono, full, void, solid), a run (bits 2-7 index RUNS)
and the solid colour (bits 8-15). Each 16-bit "big tree" keeps a 3-entry cache of recent values: leaves that
were escape markers return the cached values, and the cache is cleared at the start of every frame.
"""
from __future__ import annotations

import json
import struct
from pathlib import Path

import numpy as np

PALMAP = [4 * i + i // 16 for i in range(64)]           # 6-bit colour -> 8-bit (0x00, 0x04, ... 0x41, ... 0xFF)
RUNS = list(range(1, 60)) + [128, 256, 512, 1024, 2048]
MONO, FULL, VOID, SOLID = 0, 1, 2, 3
_ONES = int.from_bytes(b"\1" * 16, "little")
_MONO_MASKS: list[int] | None = None                     # 16-bit pixel map -> 16-byte 0x00/0xFF mask


def _mono_masks() -> list[int]:
    global _MONO_MASKS
    if _MONO_MASKS is None:
        bits = (np.arange(65536, dtype=np.uint32)[:, None] >> np.arange(16, dtype=np.uint32)) & 1
        raw = (bits * 0xFF).astype(np.uint8).tobytes()
        _MONO_MASKS = [int.from_bytes(raw[i * 16:i * 16 + 16], "little") for i in range(65536)]
    return _MONO_MASKS


class _Bits:
    """LSB-first bit reader. win[i] holds bytes i..i+6 as one integer, so a peek of up to 49 bits at any
    position is a list lookup and a shift."""

    def __init__(self, data: bytes):
        buf = np.frombuffer(bytes(data) + bytes(8), np.uint8).astype(np.uint64)
        n = len(buf) - 7
        w = np.zeros(n, np.uint64)
        for k in range(7):
            w |= buf[k:k + n] << np.uint64(8 * k)
        self.win = w.tolist()
        self.pos = 0

    def read(self, n: int) -> int:
        v = (self.win[self.pos >> 3] >> (self.pos & 7)) & ((1 << n) - 1)
        self.pos += n
        return v


class _Huff:
    """A prefix code as a lookup table over the next K bits: entry = leaf << 6 | length, or -1 - node for codes
    longer than K (finished by walking `kids` bit by bit). Leaves are numbered in stream order."""

    def __init__(self, kids: list[list[int]], codes: list[tuple[int, int]]):
        self.kids = kids                                 # internal node -> [child0, child1]; child < 0: leaf -1-c
        maxlen = max((n for _, n in codes), default=0)
        k = self.k = min(maxlen, 13)
        tbl = [0] * (1 << k)
        for leaf, (code, n) in enumerate(codes):
            if n <= k:
                for j in range(1 << (k - n)):
                    tbl[code | j << n] = leaf << 6 | n
        if maxlen > k:                                   # prefixes of long codes: node reached after k bits
            for prefix in range(1 << k):
                node = 0
                for b in range(k):
                    node = kids[node][(prefix >> b) & 1]
                    if node < 0:
                        break
                if node >= 0:
                    tbl[prefix] = -1 - node
        self.tbl = tbl
        self.mask = (1 << k) - 1

    def walk(self, node: int, win: list[int], pos: int) -> tuple[int, int]:
        """Finish a long code from internal `node` at bit `pos`: (leaf, new pos)."""
        kids = self.kids
        while node >= 0:
            node = kids[node][(win[pos >> 3] >> (pos & 7)) & 1]
            pos += 1
        return -1 - node, pos

    def get(self, br: _Bits) -> int:
        e = self.tbl[(br.win[br.pos >> 3] >> (br.pos & 7)) & self.mask]
        if e >= 0:
            br.pos += e & 63
            return e >> 6
        leaf, br.pos = self.walk(-1 - e, br.win, br.pos + self.k)
        return leaf


def _read_tree(br: _Bits, leaf) -> tuple[_Huff, list]:
    """Tree shape: flag 1 = node (0 branch, then 1 branch), flag 0 = leaf followed by leaf(br) -> value.
    Returns the code and the leaf values in leaf order."""
    kids: list[list[int]] = []
    codes: list[tuple[int, int]] = []
    values: list = []

    def rec(code: int, n: int) -> int:
        if n > 32:
            raise ValueError("Smacker tree too deep")
        if not br.read(1):
            values.append(leaf(br))
            codes.append((code, n))
            return -len(values)                          # leaf index i is stored as -1 - i
        me = len(kids)
        kids.append([0, 0])
        kids[me][0] = rec(code, n + 1)
        kids[me][1] = rec(code | 1 << n, n + 1)
        return me

    root = rec(0, 0)
    if root < 0:
        kids = []                                        # single leaf: zero-length code
    return _Huff(kids, codes), values


def _small_tree(br: _Bits) -> _Huff:
    h, values = _read_tree(br, lambda b: b.read(8))
    h.values = values
    return h


class _BigTree:
    """16-bit tree: leaf values in `recode` (mutable: the cache), `last` = the 3 cache slots."""

    def __init__(self, br: _Bits | None):
        if br is None or not br.read(1):                 # absent: every code is 0, no bits read
            self.huff, self.recode, self.last = _Huff([], [(0, 0)]), [0, 0], [1, 1, 1]
            return
        subs = []
        for _ in range(2):                               # low-byte tree, high-byte tree
            if br.read(1):
                subs.append(_small_tree(br))
                br.read(1)
            else:
                subs.append(None)                        # absent sub-tree: always 0
        esc = [br.read(16) for _ in range(3)]
        last = [-1, -1, -1]
        count = [0]

        def leaf(b: _Bits) -> int:
            lo = subs[0].values[subs[0].get(b)] if subs[0] else 0
            hi = subs[1].values[subs[1].get(b)] if subs[1] else 0
            v = lo | hi << 8
            for k in range(3):
                if v == esc[k]:
                    last[k] = count[0]
                    v = 0
                    break
            count[0] += 1
            return v

        self.huff, self.recode = _read_tree(br, leaf)
        br.read(1)
        for k in range(3):                               # unused escape: a spare slot past the leaves
            if last[k] < 0:
                last[k] = len(self.recode)
                self.recode.append(0)
        self.last = last

    def reset(self) -> None:
        for k in self.last:
            self.recode[k] = 0


def _getter(tree: _BigTree, br: _Bits):
    """Fast closure: next 16-bit value from `tree`, applying the recent-value cache."""
    tbl, mask, kbits, walk = tree.huff.tbl, tree.huff.mask, tree.huff.k, tree.huff.walk
    rec = tree.recode
    l0, l1, l2 = tree.last
    win = br.win

    def get() -> int:
        pos = br.pos
        e = tbl[(win[pos >> 3] >> (pos & 7)) & mask]
        if e >= 0:
            br.pos = pos + (e & 63)
            v = rec[e >> 6]
        else:
            leaf, br.pos = walk(-1 - e, win, pos + kbits)
            v = rec[leaf]
        if v != rec[l0]:
            rec[l2] = rec[l1]
            rec[l1] = rec[l0]
            rec[l0] = v
        return v
    return get


def _palette(chunk: bytes, pal: np.ndarray) -> np.ndarray:
    """1ccccccc: keep c+1 entries; 01cccccc ssssssss: copy c+1 old entries from s; else 3 bytes R, G, B (6 bit)."""
    old = pal.copy()
    new = pal.copy()
    i, o = 0, 0
    while i < 256 and o < len(chunk):
        t = chunk[o]
        if t & 0x80:
            i += (t & 0x7F) + 1
            o += 1
        elif t & 0x40:
            n, s = (t & 0x3F) + 1, chunk[o + 1]
            n = min(n, 256 - i, 256 - s)
            new[i:i + n] = old[s:s + n]
            i += n
            o += 2
        else:
            new[i] = [PALMAP[t & 0x3F], PALMAP[chunk[o + 1] & 0x3F], PALMAP[chunk[o + 2] & 0x3F]]
            i += 1
            o += 3
    return new


def _audio_info(word: int) -> dict:
    return {"rate": word & 0xFFFFFF, "channels": 2 if word & 0x10000000 else 1,
            "bits": 16 if word & 0x20000000 else 8, "packed": bool(word & 0x80000000),
            "bink": bool(word & 0x0C000000)}


def _unpack_audio(data: bytes) -> bytes:
    """Huffman-DPCM chunk: u32 unpacked size, then bits: data present, stereo, 16-bit, one 8-bit tree per
    sample byte (low/high per channel), base values (right channel first; 16-bit bases byte-swapped), deltas."""
    size = struct.unpack_from("<I", data, 0)[0]
    br = _Bits(data[4:])
    if not br.read(1):
        return bytes(size)
    stereo, wide = br.read(1), br.read(1)
    trees = []
    for _ in range(1 << (stereo + wide)):
        br.read(1)
        trees.append(_small_tree(br))
        br.read(1)
    tabs = [(t.tbl, t.mask, t.k, t.walk, t.values) for t in trees]
    win = br.win

    def code(i: int) -> int:
        tbl, mask, kbits, walk, values = tabs[i]
        pos = br.pos
        e = tbl[(win[pos >> 3] >> (pos & 7)) & mask]
        if e >= 0:
            br.pos = pos + (e & 63)
            return values[e >> 6]
        leaf, br.pos = walk(-1 - e, win, pos + kbits)
        return values[leaf]

    pred = [0, 0]
    if wide:
        for ch in range(stereo, -1, -1):
            v = br.read(16)
            pred[ch] = (v >> 8 | (v & 0xFF) << 8)
        n = size // 2
        out = [0] * n
        for i in range(min(stereo + 1, n)):
            out[i] = pred[i]
        for i in range(stereo + 1, n):
            ch = i & stereo
            d = code(2 * ch) | code(2 * ch + 1) << 8
            pred[ch] = (pred[ch] + d) & 0xFFFF
            out[i] = pred[ch]
        return np.array(out, np.uint16).astype("<u2").tobytes()
    for ch in range(stereo, -1, -1):
        pred[ch] = br.read(8)
    out = bytearray(size)
    for i in range(min(stereo + 1, size)):
        out[i] = pred[i]
    for i in range(stereo + 1, size):
        ch = i & stereo
        pred[ch] = (pred[ch] + code(ch)) & 0xFF
        out[i] = pred[ch]
    return bytes(out)


def _video(data: bytes, buf: bytearray, nblocks: int, trees: list[_BigTree], smk4: bool) -> None:
    """Decode one frame's blocks into `buf` (16 bytes per 4x4 block, row-major inside the block)."""
    br = _Bits(data)
    for t in trees:
        t.reset()
    mmap, mclr, full, typ = (_getter(t, br) for t in trees)
    win = br.win
    masks = _mono_masks() if nblocks else None
    blk = 0
    while blk < nblocks:
        t = typ()
        run = min(RUNS[(t >> 2) & 0x3F], nblocks - blk)
        kind = t & 3
        o = blk * 16
        if kind == VOID:
            pass
        elif kind == SOLID:
            buf[o:o + 16 * run] = bytes([t >> 8]) * (16 * run)
        elif kind == MONO:
            for b in range(run):
                clr = mclr()
                m = mmap()
                lo, hi = clr & 0xFF, clr >> 8
                v = lo * _ONES ^ ((lo ^ hi) * _ONES & masks[m])
                buf[o + 16 * b:o + 16 * b + 16] = v.to_bytes(16, "little")
        else:                                            # FULL
            mode = 0
            if smk4:                                     # 1: double, 01: half, 00: plain
                p = br.pos
                if (win[p >> 3] >> (p & 7)) & 1:
                    mode, br.pos = 1, p + 1
                elif (win[p >> 3] >> (p & 7)) & 2:
                    mode, br.pos = 2, p + 2
                else:
                    br.pos = p + 2
            for b in range(run):
                if mode == 0:                            # per row: code -> pixels 2,3; code -> pixels 0,1
                    v = 0
                    for r in range(0, 128, 32):
                        a = full()
                        v |= (full() | a << 16) << r
                elif mode == 1:                          # each code fills 2 rows: low byte x2, high byte x2
                    a, c = full(), full()
                    ra = (a & 0xFF) * 0x0101 | (a >> 8) * 0x01010000
                    rc = (c & 0xFF) * 0x0101 | (c >> 8) * 0x01010000
                    v = ra | ra << 32 | rc << 64 | rc << 96
                else:                                    # half: per 2 rows (right half, left half), repeated
                    a = full()
                    r1 = full() | a << 16
                    a = full()
                    r2 = full() | a << 16
                    v = r1 | r1 << 32 | r2 << 64 | r2 << 96
                buf[o + 16 * b:o + 16 * b + 16] = v.to_bytes(16, "little")
        blk += run


def _header(data: bytes) -> dict:
    sig, w, h, frames, rate, flags = struct.unpack_from("<4sIIIiI", data, 0)
    if sig not in (b"SMK2", b"SMK4"):
        raise ValueError("not a Smacker file")
    fps = 1000 / rate if rate > 0 else 100000 / -rate if rate < 0 else 10.0
    trees_size = struct.unpack_from("<I", data, 52)[0]
    rates = struct.unpack_from("<7I", data, 72)
    return {"smk4": sig == b"SMK4", "w": w, "h": h, "frames": frames, "fps": fps, "flags": flags,
            "trees_size": trees_size, "rates": rates}


def iter_smk(data: bytes):
    """Yield (indices, palette, {track: pcm bytes}) per frame, plus the header first."""
    hd = _header(data)
    w, h, n = hd["w"], hd["h"], hd["frames"]
    total = n + (1 if hd["flags"] & 1 else 0)
    o = 104
    sizes = [s & ~3 for s in struct.unpack_from(f"<{total}I", data, o)]
    o += 4 * total
    types = data[o:o + total]
    o += total
    tb = _Bits(data[o:o + hd["trees_size"]])
    trees = [_BigTree(tb) for _ in range(4)]             # MMAP, MCLR, FULL, TYPE
    o += hd["trees_size"]
    yield hd
    bw, bh = (w + 3) // 4, (h + 3) // 4
    buf = bytearray(bw * bh * 16)
    pal = np.zeros((256, 3), np.uint8)
    tracks = [_audio_info(r) for r in hd["rates"]]
    for f in range(n):
        frame = data[o:o + sizes[f]]
        o += sizes[f]
        p = 0
        if types[f] & 1:
            size = frame[0] * 4
            pal = _palette(frame[1:size], pal)
            p = size
        audio = {}
        for t in range(7):
            if types[f] & (2 << t):
                size = struct.unpack_from("<I", frame, p)[0]
                chunk = frame[p + 4:p + size]
                p += size
                if tracks[t]["bink"]:
                    continue                             # Bink audio: not used by these files
                audio[t] = _unpack_audio(chunk) if tracks[t]["packed"] else bytes(chunk)
        _video(frame[p:], buf, bw * bh, trees, hd["smk4"])
        img = np.frombuffer(bytes(buf), np.uint8).reshape(bh, bw, 4, 4).transpose(0, 2, 1, 3)
        img = img.reshape(bh * 4, bw * 4)[:h, :w]
        if hd["flags"] & 4:                              # Y-doubled: each row twice
            img = np.repeat(img, 2, axis=0)
        elif hd["flags"] & 2:                            # Y-interlaced: rows on alternate lines
            full_img = np.zeros((2 * h, w), np.uint8)
            full_img[0::2] = img
            img = full_img
        else:
            img = np.ascontiguousarray(img)
        yield img, pal, audio


def _out_height(hd: dict) -> int:
    return hd["h"] * 2 if hd["flags"] & 6 else hd["h"]


def decode_smk(data: bytes) -> dict:
    """{"width", "height", "fps", "frames": [(indices HxW uint8, palette 256x3 uint8)],
    "audio": [{"rate", "channels", "bits", "pcm"}] per track present (16-bit is signed LE, 8-bit unsigned)}.
    Keeps every frame in memory; export_smk streams instead."""
    it = iter_smk(data)
    hd = next(it)
    frames = []
    pcm: dict[int, list[bytes]] = {}
    for img, pal, audio in it:
        frames.append((img, pal))
        for t, b in audio.items():
            pcm.setdefault(t, []).append(b)
    return {"width": hd["w"], "height": _out_height(hd), "fps": hd["fps"], "frames": frames,
            "audio": _tracks(hd, pcm)}


def _tracks(hd: dict, pcm: dict) -> list[dict]:
    out = []
    for t, word in enumerate(hd["rates"]):
        if word & 0x40000000 or t in pcm:
            a = _audio_info(word)
            out.append({"rate": a["rate"], "channels": a["channels"], "bits": a["bits"],
                        "pcm": b"".join(pcm.get(t, []))})
    return out


def _png(indices: np.ndarray, pal: np.ndarray, path: Path) -> None:
    from PIL import Image
    im = Image.fromarray(np.ascontiguousarray(indices), "P")
    im.putpalette(pal.astype(np.uint8).tobytes())
    im.save(path)


def export_smk(data: bytes, out: Path) -> dict:
    """Like flc.export_clip: out/0.png whole, out/<n>.png = the rectangle that changed (whole frame on a
    palette change), out/clip.json {"speed_ms", "width", "height", "audio", "frames": [[x, y, w, h]]}
    (w = 0: no change), and out/audio.wav (first audio track) when the video has sound."""
    import wave
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    it = iter_smk(data)
    hd = next(it)
    rects = []
    prev = None
    pcm: dict[int, list[bytes]] = {}
    for n, (img, pal, audio) in enumerate(it):
        for t, b in audio.items():
            pcm.setdefault(t, []).append(b)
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
    tracks = _tracks(hd, pcm)
    wav = out / "audio.wav"
    if tracks:
        a = tracks[0]
        with wave.open(str(wav), "wb") as wf:
            wf.setnchannels(a["channels"])
            wf.setsampwidth(a["bits"] // 8)
            wf.setframerate(a["rate"])
            pcm = a["pcm"]
            if len(pcm) % 2:
                # WAV chunks are word-aligned and Python's wave module doesn't pad: one more silent 8-bit
                # sample keeps the file valid (Godot reads past the end otherwise)
                pcm += b"\x80"
            wf.writeframes(pcm)
    elif wav.exists():
        wav.unlink()
    meta = {"speed_ms": round(1000 / hd["fps"], 3), "width": hd["w"], "height": _out_height(hd),
            "audio": bool(tracks), "frames": rects}
    (out / "clip.json").write_text(json.dumps(meta))
    return meta


def _end_with_parent(parent: int) -> None:
    """A video worker ends when the converter is stopped (macOS, Linux; on Windows bsre.release's job object does it)."""
    import os
    import threading
    import time
    if os.name == "nt":
        return

    def watch() -> None:
        while os.getppid() == parent:
            time.sleep(1.0)
        os._exit(1)
    threading.Thread(target=watch, daemon=True).start()


def _export_one(img: str, name: str, out: str) -> str:
    """One video, in a worker process: it opens the CD image itself (nothing big crosses between processes)."""
    from .cdimage import CdImage
    video = name.upper()[:-4]
    export_smk(CdImage(img).read("/VIDEOS/" + name), Path(out) / video)
    return video


def export_videos(game_dir: Path, out: Path, workers: int | None = None) -> list[str]:
    """Every /VIDEOS/*.SMK on the install's CD image into out/<NAME>/, plus out/videos.json; nothing without
    an image. The videos decode in parallel worker processes (`workers`; default: the CPUs but one, at most 4;
    1 decodes here, one after the other), the biggest first."""
    import os
    from .cdimage import CdImage
    game_dir, out = Path(game_dir), Path(out)
    images = [p for p in game_dir.iterdir() if p.suffix.lower() in (".gog", ".iso", ".bin", ".img")]
    for img in images:
        try:
            cd = CdImage(img)
            recs = [r for r in cd._list(cd._resolve("/VIDEOS")) if not r["dir"]]
        except (ValueError, StopIteration):
            continue
        smks = sorted((r for r in recs if r["name"].upper().endswith(".SMK")), key=lambda r: -r["size"])
        names = sorted(r["name"].upper()[:-4] for r in smks)
        if workers is None:
            workers = max(1, min(4, (os.cpu_count() or 2) - 1, len(smks)))
        out.mkdir(parents=True, exist_ok=True)
        if workers <= 1 or len(smks) <= 1:
            for r in smks:
                _export_one(str(img), r["name"], str(out))
        else:
            import multiprocessing
            from concurrent.futures import ProcessPoolExecutor
            ctx = multiprocessing.get_context("spawn")   # Windows' only way; the same everywhere
            with ProcessPoolExecutor(max_workers=workers, mp_context=ctx, initializer=_end_with_parent,
                                     initargs=(os.getpid(),)) as pool:
                for f in [pool.submit(_export_one, str(img), r["name"], str(out)) for r in smks]:
                    f.result()   # a failed video fails the step
        if names:
            (out / "videos.json").write_text(json.dumps(names))
        return names
    return []
