"""XnGine BSA archives (Battlespire, Daggerfall-era) and Battlespire's LZSS compression.

Layout (from the public-domain notes in Ariscop's battlespire-tools):
  uint16 count
  uint16 type      0x100 = named records, 0x200 = numeric records
                   (some older archives have no type field; data then starts at byte 2)
  ...records, concatenated...
  footer at EOF - count * entry_size
    named   entry: char[12] name, uint16 compressed, uint32 length   (18 bytes)
    numeric entry: uint16 id,     uint16 compressed, uint32 length   (8 bytes)
  'length' is the stored (possibly compressed) size.
"""
from __future__ import annotations

import struct
from dataclasses import dataclass
from pathlib import Path

NAMED = 0x100
NUMERIC = 0x200

WINDOW = 4096
WINDOW_START = 4078  # first 4078 bytes are spaces, the rest zeros


def lzss_decompress(data: bytes) -> bytes:
    """Decode Battlespire LZSS.

    A flag byte precedes each group of 8 items, read LSB first:
      1 = literal byte
      0 = 16-bit code: byte0 = offset low 8 bits, byte1 = (offset high 4 bits << 4) | (length - 3)
    Offsets point into a 4 KiB ring buffer that starts filled with spaces (4078) then zeros,
    with writing starting at position 4078.
    """
    window = bytearray(b" " * WINDOW_START + b"\x00" * (WINDOW - WINDOW_START))
    pos = WINDOW_START
    out = bytearray()
    i = 0
    n = len(data)
    while i < n:
        flags = data[i]
        i += 1
        for bit in range(8):
            if i >= n:
                break
            if flags & (1 << bit):
                b = data[i]
                i += 1
                out.append(b)
                window[pos] = b
                pos = (pos + 1) & 0xFFF
            else:
                if i + 1 >= n:
                    i = n
                    break
                lo, hi = data[i], data[i + 1]
                i += 2
                offset = lo | ((hi & 0xF0) << 4)
                length = (hi & 0x0F) + 3
                for k in range(length):
                    b = window[(offset + k) & 0xFFF]
                    out.append(b)
                    window[pos] = b
                    pos = (pos + 1) & 0xFFF
    return bytes(out)


def lzss_compress(data: bytes) -> bytes:
    """Simple greedy encoder producing streams lzss_decompress() reads. Used for tests and,
    later, for writing modded archives. Not tuned for ratio or speed."""
    window = bytearray(b" " * WINDOW_START + b"\x00" * (WINDOW - WINDOW_START))
    pos = WINDOW_START
    out = bytearray()
    i = 0
    n = len(data)
    while i < n:
        flag_index = len(out)
        out.append(0)
        flags = 0
        for bit in range(8):
            if i >= n:
                break
            best_len, best_off = 0, 0
            max_len = min(18, n - i)
            if max_len >= 3:
                for off in range(WINDOW):
                    # only use positions whose bytes are already final relative to this match
                    l = 0
                    while l < max_len:
                        src = (off + l) & 0xFFF
                        # bytes written during this match would overwrite the ring; avoid overlap
                        # with the write cursor to keep encoder/decoder in lock-step
                        if ((src - pos) & 0xFFF) < l:
                            break
                        if window[src] != data[i + l]:
                            break
                        l += 1
                    if l > best_len:
                        best_len, best_off = l, off
                        if l == max_len:
                            break
            if best_len >= 3:
                out.append(best_off & 0xFF)
                out.append(((best_off >> 4) & 0xF0) | (best_len - 3))
                for k in range(best_len):
                    window[pos] = data[i + k]
                    pos = (pos + 1) & 0xFFF
                i += best_len
            else:
                flags |= 1 << bit
                out.append(data[i])
                window[pos] = data[i]
                pos = (pos + 1) & 0xFFF
                i += 1
        out[flag_index] = flags
    return bytes(out)


@dataclass
class BsaEntry:
    index: int
    name: str          # file name for named archives, decimal id for numeric ones
    record_id: int | None
    offset: int
    stored_size: int
    compressed: int


class BsaArchive:
    def __init__(self, data: bytes, source: str = "<bytes>"):
        self.data = data
        self.source = source
        if len(data) < 2:
            raise ValueError(f"{source}: too small to be a BSA")
        self.count = struct.unpack_from("<H", data, 0)[0]
        archive_type = struct.unpack_from("<H", data, 2)[0] if len(data) >= 4 else None
        if archive_type == NUMERIC:
            self.type, start, fmt = NUMERIC, 4, "<HHI"
        elif archive_type == NAMED:
            self.type, start, fmt = NAMED, 4, "<12sHI"
        else:
            self.type, start, fmt = None, 2, "<12sHI"  # untyped: named, data from byte 2
        size = struct.calcsize(fmt)
        footer_start = len(data) - self.count * size
        if footer_start < start:
            raise ValueError(f"{source}: footer ({self.count} entries) doesn't fit the file")
        self.entries: list[BsaEntry] = []
        offset = start
        for idx, fields in enumerate(struct.iter_unpack(fmt, data[footer_start:])):
            key, comp, length = fields
            if isinstance(key, bytes):
                name = key.split(b"\x00", 1)[0].decode("ascii", "replace")
                rid = None
            else:
                name, rid = str(key), key
            self.entries.append(BsaEntry(idx, name, rid, offset, length, comp))
            offset += length
        if offset > footer_start:
            raise ValueError(f"{source}: records overrun the footer ({offset} > {footer_start})")
        self._by_name = {e.name.upper(): e for e in self.entries}

    @classmethod
    def open(cls, path: str | Path) -> "BsaArchive":
        p = Path(path)
        return cls(p.read_bytes(), str(p))

    def names(self) -> list[str]:
        return [e.name for e in self.entries]

    def entry(self, key: str | int) -> BsaEntry:
        if isinstance(key, int):
            return self.entries[key]
        return self._by_name[key.upper()]

    def read(self, key: str | int | BsaEntry) -> bytes:
        e = key if isinstance(key, BsaEntry) else self.entry(key)
        raw = self.data[e.offset:e.offset + e.stored_size]
        return lzss_decompress(raw) if e.compressed else bytes(raw)


class LooseOverlay:
    """A loose file replaces an archived one of the same name (in the GOG data the 110 loose models that are also
    archived are byte-identical). Same read API as BsaArchive."""

    def __init__(self, archive: BsaArchive, loose: dict[str, Path]):
        self.archive = archive
        self.source = archive.source
        self.type = archive.type
        self._loose = loose
        self.entries: list[BsaEntry] = [e for e in archive.entries if e.name.upper() not in loose]
        for name, p in sorted(loose.items()):
            self.entries.append(BsaEntry(len(self.entries), name, None, -1, p.stat().st_size, 0))
        self.count = len(self.entries)
        self._by_name = {e.name.upper(): e for e in self.entries}

    def names(self) -> list[str]:
        return [e.name for e in self.entries]

    def entry(self, key: str | int) -> BsaEntry:
        if isinstance(key, int):
            return self.entries[key]
        return self._by_name[key.upper()]

    def read(self, key: str | int | BsaEntry) -> bytes:
        e = key if isinstance(key, BsaEntry) else self.entry(key)
        p = self._loose.get(e.name.upper()) if e.offset < 0 else None
        return p.read_bytes() if p is not None else self.archive.read(e)


# the first bytes a loose file of each kind must start with (GAMEDATA also holds 3D.BS6, a stray model archive)
LOOSE_MAGIC = {".bs6": b"GNRL", ".3d": b"v2.7"}


def open_with_loose(path: str | Path, suffix: str) -> LooseOverlay:
    """Open an archive with the loose `*<suffix>` files of its folder (any case) read over it; a file that doesn't
    start with its kind's LOOSE_MAGIC is skipped."""
    p = Path(path)
    magic = LOOSE_MAGIC.get(suffix.lower(), b"")
    loose = {}
    for f in p.parent.iterdir():
        if f.is_file() and f.suffix.lower() == suffix.lower():
            with f.open("rb") as fh:
                if fh.read(len(magic)) == magic:
                    loose[f.name.upper()] = f
    return LooseOverlay(BsaArchive.open(p), loose)


def build_bsa(files: list[tuple[str | int, bytes]], archive_type: int = NAMED, compress: bool = False) -> bytes:
    """Write a BSA (used by tests and future mod tooling)."""
    body = bytearray()
    footer = bytearray()
    for key, content in files:
        stored = lzss_compress(content) if compress else content
        body += stored
        if archive_type == NUMERIC:
            footer += struct.pack("<HHI", int(key), 1 if compress else 0, len(stored))
        else:
            name = str(key).encode("ascii")[:12].ljust(12, b"\x00")
            footer += struct.pack("<12sHI", name, 1 if compress else 0, len(stored))
    return struct.pack("<HH", len(files), archive_type) + bytes(body) + bytes(footer)
