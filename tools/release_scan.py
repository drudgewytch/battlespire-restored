"""The remaster ships no part of the original game: no game bytes, no converted art, no GAME.EXE tables. Every
player converts their own install. This scan is the gate for that rule.

  python tools/release_scan.py                        # git's tracked files: structure rules
  python tools/release_scan.py --game "C:/GOG Games/Battlespire"   # + fingerprints of the install
  python tools/release_scan.py --game ... --build build             # + fingerprints of the converted output
  python tools/release_scan.py --game ... --paths build/release-poc # scan a package folder instead of git

Structure rules (always):
  large-binary          error  a binary file over --max-binary-kb (default 256 KiB)
  game-file-type        error  a file whose type only the game or the converter makes (.BSA, .BS6, .SND, .glb, .wav ...)
  game-folder           error  anything under game/ that is not code, scenes, shaders, docs, export presets or
                               Blocks that repeat with a period of 8 bytes or less (zero padding, fills) are never
                               fingerprints. Hits are checked byte for byte and grown to their full length; runs
                               under 63 bytes are not reported. Compressed BSA records are matched as stored, not
                               decompressed. Converted JSON is not fingerprinted (its key names come from our own
                               code). Private terms (with --private-terms FILE, one term a line; the file stays
                               outside the repo): private-term error a name, address or build-machine path from the
                               list, in any letter case, as UTF-8 or UTF-16, in a file or a file name (and, scanning
                               git, in the commits and tags of every branch). The report gives the term's number in
                               the list, never the term. Lines that --private-allow FILE holds word for word are
                               fine; so is a plain word that an --upstream file holds in the same place (a library
                               author's name). Exit code 1 when any error is found.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import re
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
BLOCK = 32
MIN_RUN = 2 * BLOCK - 1          # the shortest run always found (and the shortest reported)
QUOTE_MAX = 256                  # a docs (.md) quote of game text up to this long is a warning, not an error
CHUNK = 64 << 20                    # read sources 64 MiB at a time (a multiple of BLOCK)

GAME_TYPES = {".bsa", ".bsi", ".bs6", ".3d", ".snd", ".flc", ".fli", ".smk", ".fnt", ".rsc", ".scl", ".gog", ".ins",
              ".exe", ".col", ".raw", ".dat", ".h2l", ".tbl", ".444", ".555", ".666", ".glb", ".gltf", ".wav",
              ".ogg", ".mp3", ".avi", ".cue", ".pck"}
PACKAGE_TYPES = {".pck", ".exe"}                 # the package's own engine files (--paths mode)
GAME_TYPE_RE = re.compile(r"\.(?:[lm]\d|\d{3})$", re.I)        # NODES.L1, NODES.M3, TINT.002, WATER.001
CODE_TYPES = {".gd", ".uid", ".tscn", ".tres", ".gdshader", ".gdshaderinc", ".godot", ".cfg", ".md", ".gitignore"}
GENERATED = "game/art/"
ART_TYPES = {".png", ".ico", ".md"}
BRANDING = "branding/"   # the project's own logo set (generated art): larger files allowed, a README required
# Files that must never be packaged or committed, by SHA-256: the official Battlespire logo and box-art icon the
# project used before it had its own art (branding/README.md).
FORBIDDEN_SHA256 = {
    "8f6bc992238bd52189f8bed831d0641e1a20a6678e30d0df98c0d3ed813b0a83": "the official Battlespire logo and box-art icon",
}
# Reviewed exceptions: path -> None (allowed) or (severity, rule, detail).
REVIEWED: dict[str, tuple[str, str, str] | None] = {
    "game/data/character_test.json": None,
    "game/data/pvp_extras.json": None,       # PVP ITEMS: the port's own extra spots (no game data)
}
# one way only to read each separator (a comma with any white space around it, or spaces and tabs): the old
# "[ ,]+|,\s*" read ", " two ways and backtracked for minutes on short hex lists
HEX_RUN = re.compile(rb"(?:(?<![0-9A-Fa-f])(?:0x)?[0-9A-Fa-f]{2}(?:[ \t]*,\s*|[ \t]+)){63}(?:0x)?[0-9A-Fa-f]{2}(?![0-9A-Fa-f])")
SKIP_INSTALL_FILES = re.compile(r"^unins\d+\.\w+$", re.I)          # the store installer's uninstaller and its data
SKIP_INSTALL_DIRS = re.compile(r"^(?:SAVE\d+|DOSBOX(?:-[\d.]+)?|cloud_saves|__support|capture|_backup.*)$", re.I)
TEXT_TYPES = {".json", ".txt", ".md", ".csv"}   # converted text is shaped by our own code (key names): not fingerprinted
CONVERTED_DIRS = ("extract", "levels", "models", "sprites", "weapons", "hud", "effects", "items", "talk", "text",
                  "monsters", "videos", "spells", "sounds", "music", "menus", "classes", "automap")


@dataclass(frozen=True)
class Finding:
    severity: str   # "error" | "warn"
    rule: str
    path: str
    detail: str = ""

    def __str__(self) -> str:
        return f"{self.severity.upper():5} {self.rule:26} {self.path}" + (f": {self.detail}" if self.detail else "")


def tracked_files(repo: Path) -> list[str]:
    out = subprocess.run(["git", "-C", str(repo), "ls-files", "-z"], check=True, capture_output=True).stdout
    return [p for p in out.decode("utf-8").split("\0") if p]


def is_binary(data: bytes) -> bool:
    return b"\0" in data[:8192]


def _suffix(path: str) -> str:
    name = path.rsplit("/", 1)[-1].lower()
    return name[name.rfind("."):] if "." in name else (name if name.startswith(".") else "")


def check_files(files: list[tuple[str, bytes]], max_binary: int = 256 * 1024) -> list[Finding]:
    """The structure rules over (repo-relative posix path, content) pairs."""
    out: list[Finding] = []
    names = {p for p, _ in files}
    for path, data in files:
        low = path.lower()
        suf = _suffix(path)
        why = FORBIDDEN_SHA256.get(hashlib.sha256(data).hexdigest())
        if why:
            out.append(Finding("error", "forbidden-file", path, why + ": never commit or package it"))
            continue
        if low.startswith(BRANDING):
            if suf not in ART_TYPES:
                out.append(Finding("error", "branding-folder", path, "only PNG / ICO art and its README.md belong in "
                                                                   + BRANDING))
            elif suf != ".md" and f"{BRANDING}README.md" not in names:
                out.append(Finding("warn", "generated-art-provenance", path, "no README.md saying how this art was made"))
            continue
        if path in REVIEWED:
            if REVIEWED[path]:
                sev, rule, detail = REVIEWED[path]
                out.append(Finding(sev, rule, path, detail))
            continue
        if suf in GAME_TYPES or GAME_TYPE_RE.search(low):
            out.append(Finding("error", "game-file-type", path, f"'{suf or low}' files come only from the game "
                                                                "or the converter"))
            continue
        if is_binary(data) and len(data) > max_binary:
            out.append(Finding("error", "large-binary", path, f"{len(data) // 1024} KiB binary"))
        if low.startswith("game/"):
            if low.startswith(GENERATED):
                if suf not in ART_TYPES:
                    out.append(Finding("error", "game-folder", path, "only PNG art and its README.md belong in "
                                                                     + GENERATED))
                elif suf == ".png" and not _has_readme(path, names):
                    out.append(Finding("warn", "generated-art-provenance", path,
                                       "no README.md saying how this art was made"))
            elif suf not in CODE_TYPES and path.rsplit("/", 1)[-1] != ".gitignore":
                out.append(Finding("error", "game-folder", path, "not code, a scene, a shader or generated art"))
        if not is_binary(data):
            m = HEX_RUN.search(data)
            if m:
                line = data.count(b"\n", 0, m.start()) + 1
                out.append(Finding("warn", "hex-dump", path, f"64+ hex bytes in a row at line {line}"))
    return out


def package_findings(files: list[tuple[str, bytes]]) -> list[Finding]:
    """The structure rules for a package folder: only the file types, and the package's own .exe and .pck are fine
    (a copied GAME.EXE is still caught by the fingerprints)."""
    return [f for f in check_files(files) if f.rule == "forbidden-file"
            or (f.rule == "game-file-type" and _suffix(f.path) not in PACKAGE_TYPES)]


def _has_readme(path: str, names: set[str]) -> bool:
    folder = path.rsplit("/", 1)[0]
    while len(folder) >= len(GENERATED) - 1:
        if f"{folder}/README.md" in names:
            return True
        folder = folder.rsplit("/", 1)[0]
    return False


def install_files(root: Path) -> list[Path]:
    """Every file of a Battlespire install worth fingerprinting: GAME.EXE, GAMEDATA, the CD image, music, pictures, the
    manual."""
    out: list[Path] = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if not SKIP_INSTALL_DIRS.match(d))
        out += [Path(dirpath, f) for f in sorted(filenames)
                if not SKIP_INSTALL_FILES.match(f) and not _is_windows_program(Path(dirpath, f))]
    return out


def _is_windows_program(path: Path) -> bool:
    """A Windows PE image (a store's launcher, an uninstaller): not the DOS game's content."""
    try:
        with open(path, "rb") as fh:
            head = fh.read(0x40)
            if len(head) < 0x40 or head[:2] != b"MZ":
                return False
            fh.seek(int.from_bytes(head[0x3C:0x40], "little"))
            return fh.read(4) == b"PE\x00\x00"
    except OSError:
        return False


def converted_files(build: Path) -> list[Path]:
    """The converter's binary output under build/ (not research notes, screenshots or test logs). Its JSON is left
    out: the key names and layout come from our own code and naturally share runs with it; game text inside it is
    covered by the install's own fingerprints."""
    out: list[Path] = []
    for d in CONVERTED_DIRS:
        if (build / d).is_dir():
            out += sorted(p for p in (build / d).rglob("*") if p.is_file() and p.suffix.lower() not in TEXT_TYPES)
    return out


# ---------- fingerprints ----------

def _np():
    import numpy as np   # the converter already needs numpy (flc, smacker, text)
    return np


def _mix(np, a, b, c, d):
    with np.errstate(over="ignore"):
        h = (a * np.uint64(0x9E3779B97F4A7C15) + b * np.uint64(0xC2B2AE3D27D4EB4F)
             + c * np.uint64(0x165667B19E3779F9) + d * np.uint64(0x27D4EB2F165667C5))
        h ^= h >> np.uint64(29)
        h *= np.uint64(0xBF58476D1CE4E5B9)
        h ^= h >> np.uint64(32)
    return h


def _window_index(files: list[tuple[str, bytes]]):
    """Hashes of every 32-byte window of every file: (sorted hashes, file index, offset)."""
    np = _np()
    hs, fs, offs = [], [], []
    for i, (_, data) in enumerate(files):
        n = len(data) - BLOCK + 1
        if n <= 0:
            continue
        a8 = np.frombuffer(data, np.uint8)
        m = len(a8) - 7
        u = np.zeros(m, np.uint64)
        for k in range(8):
            u |= a8[k:k + m].astype(np.uint64) << np.uint64(8 * k)
        a, b, c, d = u[0:n], u[8:8 + n], u[16:16 + n], u[24:24 + n]
        # fills: three of the four 8-byte words equal (zero padding with one stray byte, repeated patterns)
        keep = ~(((a == b) & (b == c)) | ((a == b) & (b == d)) | ((a == c) & (c == d)) | ((b == c) & (c == d)))
        idx = np.nonzero(keep)[0]
        hs.append(_mix(np, a[idx], b[idx], c[idx], d[idx]))
        fs.append(np.full(len(idx), i, np.int32))
        offs.append(idx.astype(np.int64))
    if not hs:
        return np.zeros(0, np.uint64), np.zeros(0, np.int32), np.zeros(0, np.int64)
    h, f, o = np.concatenate(hs), np.concatenate(fs), np.concatenate(offs)
    order = np.argsort(h, kind="stable")
    return h[order], f[order], o[order]


def _counting(run: bytes) -> bool:
    """A counting table: read as 32-bit words at some alignment, zeros then a steady count (78, 79, 80 ... or 1..8),
    as a model's index list holds. It matches any table in the game that counts and carries nothing of it."""
    for a in range(4):
        n = (len(run) - a) // 4
        w = [int.from_bytes(run[a + 4 * i:a + 4 * i + 4], "little") for i in range(n)]
        while w and w[0] == 0:
            w.pop(0)
        while w and w[-1] == 0:
            w.pop()
        if len(w) >= 2:
            step = w[1] - w[0]
            if 0 < abs(step) <= 0xFFFF and all(w[i + 1] - w[i] == step for i in range(len(w) - 1)):
                return True
    return False


def fingerprint_scan(sources: list[Path], files: list[tuple[str, bytes]], label_root: Path | None = None,
                     upstream: list[bytes] | None = None, distinct: int = 0) -> list[Finding]:
    """game-bytes findings: runs of 63+ bytes of any source file found inside any of `files`. A run that an
    upstream file holds too (`upstream`: the verified engine and Python files a package ships) is the warning
    shared-with-upstream instead: a table or text common to both, not something this project copied.
    `distinct` > 0 (the map download's scan of a level against converted levels, which share endless common blocks:
    unit normals, repeated vertices): a 32-byte window found more than `distinct` times in `files` is left out, and
    each source block is looked up only the first time it comes (in that source or an earlier one). A copied level is
    still caught by its own blocks; the common ones would cost minutes."""
    np = _np()
    sh, sf, so = _window_index(files)
    if distinct > 0 and len(sh):
        _, inv, cnt = np.unique(sh, return_inverse=True, return_counts=True)
        keep = cnt[inv] <= distinct
        sh, sf, so = sh[keep], sf[keep], so[keep]
    if len(sh) == 0:
        return []
    seen = np.zeros(0, np.uint64)
    best: dict[tuple[int, str, bool], tuple[int, int, int]] = {}   # (file, source, shared) -> (length, offs)
    spans: dict[int, list[tuple[int, int]]] = {}             # file -> runs already found (start, end)
    for src in sources:
        label = src.relative_to(label_root).as_posix() if label_root and src.is_relative_to(label_root) else \
            (src.relative_to(src.parents[1]).as_posix() if src.parent.name.upper() == "GAMEDATA" else src.name)
        with open(src, "rb") as fh:
            base = 0
            while True:
                chunk = fh.read(CHUNK)
                if not chunk:
                    break
                usable = len(chunk) // BLOCK * BLOCK
                if usable:
                    q = np.frombuffer(chunk, "<u8", usable // 8).reshape(-1, 4)
                    qh = _mix(np, q[:, 0], q[:, 1], q[:, 2], q[:, 3])
                    lo = np.searchsorted(sh, qh, "left")
                    hi = np.searchsorted(sh, qh, "right")
                    hits = np.nonzero(hi > lo)[0]
                    if distinct > 0 and len(hits):
                        _, first = np.unique(qh[hits], return_index=True)
                        hits = hits[np.sort(first)]
                        hits = hits[~np.isin(qh[hits], seen)]
                        seen = np.union1d(seen, qh[hits])
                    for j in hits:
                        goff = base + int(j) * BLOCK
                        for k in range(int(lo[j]), int(hi[j])):
                            fi, toff = int(sf[k]), int(so[k])
                            if any(a <= toff and toff + BLOCK <= b for a, b in spans.get(fi, ())):
                                continue
                            span = _grow(fh, goff, files[fi][1], toff, chunk, base)
                            if span is None or span[0] < MIN_RUN:
                                continue
                            length, tstart, gstart = span
                            if len(set(files[fi][1][tstart:tstart + length])) < 8:
                                continue   # a fill (zeros with a stray byte), not content
                            if _counting(files[fi][1][tstart:tstart + length]):
                                continue   # a counting table (an index list), not content
                            spans.setdefault(fi, []).append((tstart, tstart + length))
                            # a run upstream holds too is kept apart, so it never hides a real copy
                            run = files[fi][1][tstart:tstart + length]
                            key = (fi, label, bool(upstream) and any(run in blob for blob in upstream))
                            if key not in best or length > best[key][0]:
                                best[key] = (length, tstart, gstart)
                base += len(chunk)
    out = []
    for (fi, label, shared), (length, tstart, gstart) in sorted(best.items()):
        path, data = files[fi]
        run = data[tstart:tstart + length]
        if shared:
            out.append(Finding("warn", "shared-with-upstream", path, f"{length} bytes at offset {tstart} match "
                               f"{label} at offset {gstart}, and an upstream file holds them too"))
        elif path.endswith(".md") and length <= QUOTE_MAX and all(32 <= c < 127 for c in run):
            out.append(Finding("warn", "quoted-game-text", path, f"{length} bytes at offset {tstart} quote {label} at "
                               f"offset {gstart}: {run.decode('ascii')!r}"))
        else:
            out.append(Finding("error", "game-bytes", path,
                               f"{length} bytes at offset {tstart} match {label} at offset {gstart}"))
    return out


def _prefix(a: bytes, b: bytes) -> int:
    """Length of the common prefix (binary search on slice equality: no Python loop per byte)."""
    lo, hi = 0, min(len(a), len(b))
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if a[:mid] == b[:mid]:
            lo = mid
        else:
            hi = mid - 1
    return lo


def _suffix_len(a: bytes, b: bytes) -> int:
    lo, hi = 0, min(len(a), len(b))
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if a[len(a) - mid:] == b[len(b) - mid:]:
            lo = mid
        else:
            hi = mid - 1
    return lo


def _grow(fh, goff: int, data: bytes, toff: int, chunk: bytes = b"", base: int = 0) -> tuple[int, int, int] | None:
    """Check the hit byte for byte and grow it both ways: (length, start in data, start in src) or None. The source
    is read from `chunk` (its bytes from offset `base`) when the run stays inside it, else from the file, in a small
    window that doubles only while the run reaches its edge (most hits are short)."""
    def read(off: int, n: int) -> bytes:
        if base <= off and off + n <= base + len(chunk):
            return chunk[off - base:off - base + n]
        fh.seek(off)
        return fh.read(n)

    pos = fh.tell()
    try:
        if read(goff, BLOCK) != data[toff:toff + BLOCK]:
            return None
        lo, step = 0, 256         # bytes matched before the block
        while True:
            want = min(step, toff - lo, goff - lo)
            if want <= 0:
                break
            g = read(goff - lo - want, want)
            k = _suffix_len(g, data[toff - lo - want:toff - lo])
            lo += k
            if k < want:
                break
            step *= 2
        hi, step = BLOCK, 256     # bytes matched from the block's start
        while toff + hi < len(data):
            g = read(goff + hi, min(step, len(data) - toff - hi))
            k = _prefix(g, data[toff + hi:toff + hi + len(g)])
            hi += k
            if k < len(g) or not g:
                break
            step *= 2
        return lo + hi, toff - lo, goff - lo
    finally:
        fh.seek(pos)


# ---------- generated art: no pixels cut from converted images ----------

ART_MIN_COLOURS = 4   # a tile with fewer colours (a sprite's dark outline, a flat fill) matches by chance
_TILE_A = 0x9E3779B97F4A7C15
_TILE_B = 0xC2B2AE3D27D4EB4F


def _rgba(path: Path):
    from PIL import Image
    np = _np()
    with Image.open(path) as im:
        a = np.ascontiguousarray(np.asarray(im.convert("RGBA"), dtype=np.uint8))
    return a.view(np.uint32)[..., 0]           # one 32-bit value per pixel


def _tile_hashes(px, tile: int):
    """A hash of every tile x tile window (top-left at each pixel where it fits): uint64, wrapping."""
    np = _np()
    h, w = px.shape
    if h < tile or w < tile:
        return np.zeros((0, 0), dtype=np.uint64)
    with np.errstate(over="ignore"):
        p = px.astype(np.uint64) * np.uint64(0xFF51AFD7ED558CCD) + np.uint64(1)
        rows = np.zeros((h, w - tile + 1), dtype=np.uint64)
        for j in range(tile):
            rows = rows * np.uint64(_TILE_B) + p[:, j:w - tile + 1 + j]
        out = np.zeros((h - tile + 1, w - tile + 1), dtype=np.uint64)
        for i in range(tile):
            out = out * np.uint64(_TILE_A) + rows[i:h - tile + 1 + i]
    return out


def art_tile_scan(art: list[Path], converted: list[Path], tile: int = 8,
                  label_root: Path | None = None) -> list[Finding]:
    """Rule art-copies-game-pixels: a tile x tile piece of generated art (on its tile grid, with content: at least
    ART_MIN_COLOURS colours and at least half its pixels opaque) equal to the same-sized piece of a converted PNG at
    any offset. Recoloured or redrawn art does not match; a pasted piece of at least 2 * tile - 1 pixels each way
    always holds one whole grid tile."""
    np = _np()
    wanted: dict[int, list[tuple[int, int, int]]] = {}     # hash -> [(art index, x, y)]
    arts = []
    for ai, path in enumerate(art):
        px = _rgba(path)
        arts.append(px)
        hs = _tile_hashes(px, tile)
        for y in range(0, px.shape[0] - tile + 1, tile):
            for x in range(0, px.shape[1] - tile + 1, tile):
                t = px[y:y + tile, x:x + tile]
                if len(np.unique(t)) < ART_MIN_COLOURS or int(((t >> np.uint32(24)) > 0).sum()) * 2 < tile * tile:
                    continue                       # flat, two or three colours, or mostly transparent: not content
                wanted.setdefault(int(hs[y, x]), []).append((ai, x, y))
    if not wanted:
        return []
    keys = np.fromiter(wanted.keys(), dtype=np.uint64, count=len(wanted))
    hits: dict[int, tuple[int, int, int, Path, int, int]] = {}   # art index -> (count, ax, ay, converted, cx, cy)
    for cpath in converted:
        try:
            cpx = _rgba(cpath)
        except Exception:
            continue
        hs = _tile_hashes(cpx, tile)
        if hs.size == 0:
            continue
        for cy, cx in zip(*np.nonzero(np.isin(hs, keys))):
            for ai, ax, ay in wanted[int(hs[cy, cx])]:
                if np.array_equal(arts[ai][ay:ay + tile, ax:ax + tile], cpx[cy:cy + tile, cx:cx + tile]):
                    n = hits.get(ai, (0,))[0]
                    hits[ai] = (n + 1, ax, ay, cpath, int(cx), int(cy)) if n == 0 else (n + 1, *hits[ai][1:])
    out = []
    for ai, (n, ax, ay, cpath, cx, cy) in sorted(hits.items()):
        cl = cpath.relative_to(label_root).as_posix() if label_root and cpath.is_relative_to(label_root) else cpath.name
        out.append(Finding("error", "art-copies-game-pixels", _label(art[ai]),
                           f"{n} tile match(es) of {tile} x {tile} pixels; first: ({ax}, {ay}) = {cl} at ({cx}, {cy})"))
    return out


def _label(p: Path) -> str:
    try:
        return p.resolve().relative_to(REPO).as_posix()
    except ValueError:
        return p.as_posix()


def generated_art(repo: Path) -> list[Path]:
    return sorted(repo / p for p in tracked_files(repo) if p.startswith(GENERATED) and p.lower().endswith(".png"))


# ---------- private terms ----------

SHORT_TERM = 7        # a plain word shorter than this only counts in a binary when it stands on its own (chance hits)
CONTEXT = 12          # the bytes either side that must match for a hit to be upstream's own
ALNUM = frozenset(b"0123456789abcdefghijklmnopqrstuvwxyz")


def read_lines(path: Path) -> list[str]:
    return [t.strip() for t in path.read_text(encoding="utf-8-sig").splitlines() if t.strip()]


def _is_word(term: str) -> bool:
    """A plain word or name; the rest (a path, an address) is never anyone else's."""
    return not re.search(r"[\\/:@]", term)


def _forms(term: str) -> list[str]:
    """The ways a term is written: a path with either slash, or with its backslashes doubled (JSON, code)."""
    low = term.lower()
    fwd = low.replace("\\", "/")
    back = fwd.replace("/", "\\")
    return list(dict.fromkeys([low] if "://" in low else [fwd, back, back.replace("\\", "\\\\")]))


def _alone(data: bytes, at: int, end: int, step: int) -> bool:
    before = data[at - step] if at >= step else 0
    after = data[end] if end < len(data) else 0
    return before not in ALNUM and after not in ALNUM


def private_scan(files: list[tuple[str, bytes]], terms: list[str], allow=(), upstream=()) -> list[Finding]:
    """The terms found in (path, content) pairs. Findings never hold a term: they name its number in the list."""
    pats = [(n, _is_word(t), [(f.encode(enc), step) for f in _forms(t) for enc, step in (("utf-8", 1), ("utf-16-le", 2))])
            for n, t in enumerate(terms, 1)]
    allowed = {a.strip() for a in allow}
    ups = [u.lower().replace(b"\r\n", b"\n") for u in upstream]
    mask = re.compile("|".join(re.escape(f) for t in sorted(terms, key=len, reverse=True) for f in _forms(t)), re.I)
    out: list[Finding] = []
    for path, data in files:
        shown = mask.sub("<private>", path)
        if shown != path:
            out.append(Finding("error", "private-term", shown, "in the file's name"))
        low = data.lower()
        binary = is_binary(data)
        for n, word, forms in pats:
            hits = []
            for pat, step in forms:
                at = low.find(pat)
                while at >= 0:
                    end = at + len(pat)
                    ok = word and binary and len(pat) // step < SHORT_TERM and not _alone(low, at, end, step)
                    if not ok and word and ups:
                        ctx = low[max(0, at - CONTEXT):end + CONTEXT]
                        ctx = ctx.replace(b"\r\n", b"\n").strip(b"\r\n")     # a notice copied with other line ends
                        ok = any(ctx in u for u in ups)
                    if not ok and allowed and not binary:
                        a, b = data.rfind(b"\n", 0, at) + 1, data.find(b"\n", end)
                        ok = data[a:b if b >= 0 else len(data)].decode("utf-8", "replace").strip() in allowed
                    if not ok:
                        hits.append(at)
                    at = low.find(pat, end)
            if hits:
                first = min(hits)
                line = data.count(b"\n", 0, first) + 1
                where = f"byte {first}" if binary else f"line {line}"
                out.append(Finding("error", "private-term", shown, f"term {n} of the list, {len(hits)} time(s), "
                                                                   f"first at {where}"))
    return out


def git_history(repo: Path) -> list[tuple[str, bytes]]:
    """Who wrote every commit and tag, and what they wrote, as files to scan."""
    def git(*a: str) -> bytes:
        return subprocess.run(["git", "-C", str(repo), *a], check=True, capture_output=True).stdout
    return [("(git commits)", git("log", "--all", "--format=%an <%ae>%n%cn <%ce>%n%B")),
            ("(git branches and tags)", git("for-each-ref", "--format=%(refname) %(taggername) %(taggeremail) %(contents)"))]


# ---------- command line ----------

def _collect(paths: list[str]) -> list[tuple[str, bytes]]:
    out = []
    for p in paths:
        p = Path(p)
        items = sorted(q for q in p.rglob("*") if q.is_file()) if p.is_dir() else [p]
        for q in items:
            out.append((q.as_posix(), q.read_bytes()))
    return out


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--repo", default=str(REPO), help="the git checkout to scan (default: this one)")
    ap.add_argument("--game", default=os.environ.get("BATTLESPIRE_DIR"),
                    help="a Battlespire install to fingerprint (default: $BATTLESPIRE_DIR)")
    ap.add_argument("--build", help="also fingerprint the converter's output in this build folder")
    ap.add_argument("--paths", nargs="+", help="scan these files or folders (a package) instead of git's files")
    ap.add_argument("--upstream", nargs="+", default=[],
                    help="with --paths: verified upstream files or folders the package ships (the engine template, "
                         "the embedded Python): identical files are not fingerprinted, shared runs are warnings")
    ap.add_argument("--art", action="store_true",
                    help="also check generated art (game/art) for pixels cut from the converted PNGs")
    ap.add_argument("--private-terms", help="a file of names, addresses and paths that must not ship, one a line")
    ap.add_argument("--private-allow", help="a file of whole lines that may hold a private term")
    ap.add_argument("--max-binary-kb", type=int, default=256)
    args = ap.parse_args(argv)
    if args.art and not args.build:
        ap.error("--art needs --build (the converted PNGs to compare against)")
    terms = read_lines(Path(args.private_terms)) if args.private_terms else []
    if args.private_terms and not terms:
        ap.error("the --private-terms file holds no terms")
    t0 = time.time()
    if args.paths:
        files = _collect(args.paths)
        findings = package_findings(files)
        what = f"{len(files)} package files"
    else:
        repo = Path(args.repo)
        files = [(p, (repo / p).read_bytes()) for p in tracked_files(repo) if (repo / p).is_file()]
        findings = check_files(files, args.max_binary_kb * 1024)
        what = f"{len(files)} tracked files"
    print(f"scanning {what} ({sum(len(d) for _, d in files) / 1e6:.1f} MB)")
    upstream: list[bytes] = []
    fp_files = files
    if args.upstream:
        import hashlib
        upstream = [d for _, d in _collect(args.upstream)]
        known = {hashlib.sha256(d).digest() for d in upstream}
        fp_files = [(p, d) for p, d in files if hashlib.sha256(d).digest() not in known]
        print(f"{len(files) - len(fp_files)} file(s) identical to upstream: not fingerprinted")
    if terms:
        if args.paths:       # names within each scanned folder: where the folder itself lies is not shipped
            named = [(q.relative_to(p).as_posix() if p.is_dir() else q.name, q) for p in map(Path, args.paths)
                     for q in ([x for x in sorted(p.rglob("*")) if x.is_file()] if p.is_dir() else [p])]
            mine = [(n, q.read_bytes()) for n, q in named]
        else:
            mine = files + git_history(repo)
        print(f"looking for {len(terms)} private terms in {len(mine)} files")
        findings += private_scan(mine, terms, read_lines(Path(args.private_allow)) if args.private_allow else (), upstream)
    if args.game:
        srcs = install_files(Path(args.game))
        print(f"fingerprinting against {len(srcs)} install files "
              f"({sum(s.stat().st_size for s in srcs) / 1e6:.0f} MB)")
        findings += fingerprint_scan(srcs, fp_files, Path(args.game), upstream=upstream)
    else:
        print("no install given (--game or BATTLESPIRE_DIR): fingerprints skipped")
    if args.build:
        srcs = converted_files(Path(args.build))
        print(f"fingerprinting against {len(srcs)} converted files "
              f"({sum(s.stat().st_size for s in srcs) / 1e6:.0f} MB)")
        findings += fingerprint_scan(srcs, files, Path(args.build))
    if args.art:
        art = generated_art(Path(args.repo))
        conv = [p for p in converted_files(Path(args.build)) if p.suffix.lower() == ".png"]
        print(f"pixel tiles: {len(art)} generated PNGs against {len(conv)} converted PNGs")
        findings += art_tile_scan(art, conv, label_root=Path(args.build))
    for f in findings:
        print(f)
    errors = sum(f.severity == "error" for f in findings)
    warns = len(findings) - errors
    print(f"{'FAIL' if errors else 'PASS'}: {errors} error(s), {warns} warning(s) in {time.time() - t0:.1f} s")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
