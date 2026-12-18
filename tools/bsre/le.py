"""Loader for LE (linear executable) programs, as produced by Watcom C for DOS extenders.

Layout (offsets from the LE header unless noted):
  0x14 page count · 0x18/0x1C EIP object + offset · 0x28 page size · 0x2C bytes on last page
  0x40/0x44 object table offset + count · 0x48 object page map · 0x68 fixup page table
  0x6C fixup record table · 0x80 data pages (offset from the start of the FILE)
Object table entry (24 bytes): virtual size, base address, flags, first page (1-based), page count.
Page map entry (4 bytes): page number (big-endian 24 bits) + flags.
Fixups: per logical page, records of: source type, flags, source offset (or a list), target.
Only internal-reference targets are resolved (DOS extender programs have no imports).
Like the real loader, resolved fixups are applied to the loaded bytes (32-bit offsets, 16:32
pointer offsets, 32-bit self-relative), so code shows final addresses.
"""
from __future__ import annotations

import struct
from dataclasses import dataclass
from pathlib import Path

OBJ_EXEC = 0x0004


@dataclass
class LeObject:
    index: int      # 1-based, as fixups refer to it
    base: int
    size: int
    flags: int
    data: bytes


class LeImage:
    def __init__(self, raw: bytes) -> None:
        if raw[:2] != b"MZ":
            raise ValueError("not an MZ executable")
        le = struct.unpack_from("<I", raw, 0x3C)[0]
        if raw[le:le + 2] != b"LE":
            raise ValueError("no LE header")
        self.le_offset = le
        u32 = lambda off: struct.unpack_from("<I", raw, le + off)[0]
        page_size, last_page = u32(0x28), u32(0x2C)
        npages = u32(0x14)
        data_pages = u32(0x80)
        page_map_off = le + u32(0x48)

        def page_bytes(logical: int) -> bytes:  # logical page: 1-based page map index
            hi, lo, _flags = struct.unpack_from(">HBB", raw, page_map_off + (logical - 1) * 4)
            num = (hi << 8) | lo
            start = data_pages + (num - 1) * page_size
            size = last_page if num == npages and last_page else page_size
            return raw[start:start + size]

        self.objects: list[LeObject] = []
        page_owner: dict[int, tuple[LeObject, int]] = {}  # logical page -> (object, page index in it)
        tbl = le + u32(0x40)
        for k in range(u32(0x44)):
            vsize, base, flags, first, count, _ = struct.unpack_from("<6I", raw, tbl + k * 24)
            buf = bytearray()
            for p in range(count):
                buf += page_bytes(first + p).ljust(page_size, b"\x00")
            buf = bytes(buf[:vsize].ljust(vsize, b"\x00"))
            obj = LeObject(k + 1, base, vsize, flags, buf)
            self.objects.append(obj)
            for p in range(count):
                page_owner[first + p] = (obj, p)

        eip_obj, eip = u32(0x18), u32(0x1C)
        self.entry = self.objects[eip_obj - 1].base + eip if eip_obj else 0

        self.fixups: dict[int, int] = {}
        self._apply: list[tuple[int, int, int]] = []  # (source address, target, source type)
        fpt, frt = le + u32(0x68), le + u32(0x6C)
        total_pages = sum(1 for _ in page_owner) and max(page_owner)
        for logical in range(1, total_pages + 1):
            start, end = struct.unpack_from("<2I", raw, fpt + (logical - 1) * 4)
            owner = page_owner.get(logical)
            pos, stop = frt + start, frt + end
            while pos < stop:
                pos = self._fixup(raw, pos, owner, page_size)
        self._relocate()

    def _relocate(self) -> None:
        bufs = {o.index: bytearray(o.data) for o in self.objects}
        for src, target, stype in self._apply:
            o = self.object_at(src)
            if o is None:
                continue
            at = src - o.base
            if stype in (0x07, 0x06) and at + 4 <= o.size:
                struct.pack_into("<I", bufs[o.index], at, target & 0xFFFFFFFF)
            elif stype == 0x08 and at + 4 <= o.size:
                struct.pack_into("<i", bufs[o.index], at, target - (src + 4))
        for o in self.objects:
            o.data = bytes(bufs[o.index])
        del self._apply

    def _fixup(self, raw: bytes, pos: int, owner, page_size: int) -> int:
        src, flags = raw[pos], raw[pos + 1]
        pos += 2
        if src & 0x20:  # source list
            count = raw[pos]
            pos += 1
            offsets = None
        else:
            offsets = [struct.unpack_from("<h", raw, pos)[0]]
            pos += 2
        target = None
        kind = flags & 0x03
        if kind == 0:  # internal reference
            if flags & 0x40:
                objnum = struct.unpack_from("<H", raw, pos)[0]
                pos += 2
            else:
                objnum = raw[pos]
                pos += 1
            toff = 0
            if (src & 0x0F) != 0x02:  # selector fixups have no offset
                if flags & 0x10:
                    toff = struct.unpack_from("<I", raw, pos)[0]
                    pos += 4
                else:
                    toff = struct.unpack_from("<H", raw, pos)[0]
                    pos += 2
            if 1 <= objnum <= len(self.objects):
                target = self.objects[objnum - 1].base + toff
        elif kind == 1:  # import by ordinal: module (1/2 bytes) + ordinal (1/2/4 bytes)
            pos += 2 if flags & 0x40 else 1
            pos += 1 if flags & 0x80 else (4 if flags & 0x10 else 2)
        elif kind == 2:  # import by name: module + name offset
            pos += 2 if flags & 0x40 else 1
            pos += 4 if flags & 0x10 else 2
        else:  # internal entry table
            pos += 2 if flags & 0x40 else 1
        if flags & 0x04:  # additive value
            pos += 4 if flags & 0x20 else 2
        if offsets is None:
            offsets = list(struct.unpack_from(f"<{count}h", raw, pos))
            pos += 2 * count
        if target is not None and owner is not None:
            obj, page_idx = owner
            for off in offsets:
                addr = obj.base + page_idx * page_size + off
                self.fixups[addr] = target
                self._apply.append((addr, target, src & 0x0F))
        return pos

    @classmethod
    def open(cls, path: str | Path) -> "LeImage":
        return cls(Path(path).read_bytes())

    def object_at(self, addr: int) -> LeObject | None:
        for o in self.objects:
            if o.base <= addr < o.base + o.size:
                return o
        return None

    def read(self, addr: int, n: int) -> bytes:
        o = self.object_at(addr)
        if o is None:
            raise ValueError(f"address {addr:#x} is not in any object")
        return o.data[addr - o.base:addr - o.base + n]
