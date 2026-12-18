"""Battlespire .3D models (XnGine, close to Daggerfall's ARCH3D records).

Header: char[4] version (e.g. "v2.7") + 15 x uint32:
  pointCount, planeCount, radius, unk1, unk2, planeDataOffset, objectListOffset, objectCount,
  unk3, unk4, unk5, pointListOffset, normalListOffset, unk6, planeListOffset
Points: 3 x int32 each.
Plane list: per plane a 10-byte header (uint8 pointCount, uint8 own light 0-63 (Plane.self_light),
uint16 texture, 6 more bytes; the texture code is 32-bit, see textures.plane_code) then
pointCount x (uint32 point byte-offset, int16 u, int16 v). Point index = offset / 12.
Normals: 3 x int32 per plane.
Per Ariscop's notes, Battlespire applies textures from the level files, not the model.

Verified on the GOG release: points are 24.8 fixed point (divide by 256 to get level units);
normals are unit vectors x 256; corner order (v1-v0)x(v2-v0) always agrees with the stored
normal; u/v are signed deltas from the previous corner (see Plane.texcoords).
UNVERIFIED: the UV unit (probably texels x 16), how `texture` maps to a BSI file, and the
header/plane unknowns.
"""
from __future__ import annotations

import struct
from dataclasses import dataclass

HEADER = struct.Struct("<4s15I")


@dataclass
class Plane:
    texture: int
    unk1: int
    unk2: bytes
    point_ids: list[int]
    uvs: list[tuple[int, int]]
    normal: tuple[int, int, int] | None

    def planar_texcoords(self, points: list[tuple[int, int, int]]) -> list[tuple[float, float]]:
        """Texture coordinates as the game applies them: a planar mapping fixed by the first three
        corners (their running-sum UVs); later corners take their UV from that mapping, because the
        game never reads the UVs stored on them (GAME.EXE per-plane set-up)."""
        tc = self.texcoords
        if len(self.point_ids) <= 3:
            return tc
        p = [points[i] for i in self.point_ids]
        sub = lambda a, b: (a[0] - b[0], a[1] - b[1], a[2] - b[2])
        dot = lambda a, b: a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
        e1, e2 = sub(p[1], p[0]), sub(p[2], p[1])
        l1 = dot(e1, e1)
        if l1 == 0:
            return tc
        t = dot(e1, e2) / l1
        e2o = (e2[0] - t * e1[0], e2[1] - t * e1[1], e2[2] - t * e1[2])
        l2 = dot(e2o, e2o)
        if l2 == 0:
            return tc
        d1 = (tc[1][0] - tc[0][0], tc[1][1] - tc[0][1])          # UV change along e1
        d2 = (tc[2][0] - tc[1][0] - t * d1[0], tc[2][1] - tc[1][1] - t * d1[1])  # along e2o
        out = list(tc[:3])
        for q in p[3:]:
            d = sub(q, p[0])
            a, b = dot(d, e1) / l1, dot(d, e2o) / l2
            out.append((tc[0][0] + a * d1[0] + b * d2[0], tc[0][1] + a * d1[1] + b * d2[1]))
        return out

    @property
    def self_light(self) -> int:
        """Header byte 1: the face's own light, 0-63 (GAME.EXE 0x8D010: a wall's light total starts at
        byte1 << 8 plus the level ambient before the lights are added, capped at 16128; 63 = full bright)."""
        return self.unk1

    @property
    def texcoords(self) -> list[tuple[int, int]]:
        """Absolute (u, v) per corner: running sum of the stored deltas."""
        out, u, v = [], 0, 0
        for du, dv in self.uvs:
            u += du
            v += dv
            out.append((u, v))
        return out


@dataclass
class Model:
    version: str
    radius: int
    points: list[tuple[int, int, int]]
    planes: list[Plane]
    header: tuple

    def to_obj(self, scale: float = 1.0) -> str:
        lines = [f"# Battlespire .3D {self.version}: {len(self.points)} points, {len(self.planes)} planes"]
        for x, y, z in self.points:
            # XnGine is Y-down; flip Y so models stand upright in Y-up tools
            lines.append(f"v {x * scale} {-y * scale} {z * scale}")
        for p in self.planes:
            if len(p.point_ids) >= 3:
                lines.append("f " + " ".join(str(i + 1) for i in reversed(p.point_ids)))
        return "\n".join(lines) + "\n"


def parse_3d(raw: bytes) -> Model:
    if len(raw) < HEADER.size:
        raise ValueError("too small for a .3D header")
    hdr = HEADER.unpack_from(raw, 0)
    version = hdr[0].decode("ascii", "replace")
    (point_count, plane_count, radius, _u1, _u2, _plane_data_off, _obj_list_off, _obj_count,
     _u3, _u4, _u5, point_off, normal_off, _u6, plane_off) = hdr[1:]
    points = list(struct.iter_unpack("<3i", raw[point_off:point_off + point_count * 12]))
    normals = list(struct.iter_unpack("<3i", raw[normal_off:normal_off + plane_count * 12])) \
        if normal_off and normal_off + plane_count * 12 <= len(raw) else []
    planes: list[Plane] = []
    p = plane_off
    for k in range(plane_count):
        cnt, unk1, tex = struct.unpack_from("<BBH", raw, p)
        unk2 = bytes(raw[p + 4:p + 10])
        p += 10
        ids, uvs = [], []
        for _ in range(cnt):
            off, u, v = struct.unpack_from("<Ihh", raw, p)
            p += 8
            ids.append(off // 12)
            uvs.append((u, v))
        planes.append(Plane(tex, unk1, unk2, ids, uvs, tuple(normals[k]) if k < len(normals) else None))
    bad = [i for pl in planes for i in pl.point_ids if i >= len(points)]
    if bad:
        raise ValueError(f"{len(bad)} plane corners reference missing points (first: {bad[0]})")
    return Model(version, radius, points, planes, hdr)
