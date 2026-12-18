"""Brush geometry: a convex brush's faces from its planes, and texture coordinates.

A face's plane goes through its three points; its outward normal is normalize((p3 - p1) x (p2 - p1)) (TrenchBroom's
and Quake's convention: the brush is where every plane's dot(n, x) <= d). Each face's polygon is a large square on
its plane clipped by every other plane. Polygons come back counter-clockwise seen from outside.
"""
from __future__ import annotations

import math
from dataclasses import dataclass

from .mapfile import Face, Vec3

EPS = 1e-4
HUGE = 1 << 17   # larger than any map (TrenchBroom's soft bounds are +-4096 here)


def sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def norm(a):
    n = math.sqrt(dot(a, a))
    return (a[0] / n, a[1] / n, a[2] / n) if n > 1e-9 else None


@dataclass
class Polygon:
    face: Face
    verts: list[Vec3]
    normal: Vec3


def face_plane(face: Face) -> tuple[Vec3, float] | None:
    p1, p2, p3 = face.points
    n = norm(cross(sub(p3, p1), sub(p2, p1)))
    if n is None:
        return None
    return n, dot(n, p1)


def _base_winding(n: Vec3, d: float) -> list[Vec3]:
    a = (0.0, 0.0, 1.0) if abs(n[2]) < 0.9 else (1.0, 0.0, 0.0)
    u = norm(cross(a, n))
    w = cross(n, u)
    c = (n[0] * d, n[1] * d, n[2] * d)
    return [tuple(c[i] + HUGE * (su * u[i] + sw * w[i]) for i in range(3))
            for su, sw in ((-1, -1), (1, -1), (1, 1), (-1, 1))]


def _clip(poly: list[Vec3], n: Vec3, d: float) -> list[Vec3]:
    out: list[Vec3] = []
    for i, a in enumerate(poly):
        b = poly[(i + 1) % len(poly)]
        da, db = dot(n, a) - d, dot(n, b) - d
        if da <= EPS:
            out.append(a)
        if (da < -EPS and db > EPS) or (da > EPS and db < -EPS):
            t = da / (da - db)
            out.append(tuple(a[k] + (b[k] - a[k]) * t for k in range(3)))
    return out


def _snap(v: float) -> float:
    r = round(v)
    return float(r) if abs(v - r) < 1e-3 else round(v, 4)


def brush_polygons(faces: list[Face]) -> list[Polygon]:
    planes: list[tuple[Face, Vec3, float]] = []
    for f in faces:
        p = face_plane(f)
        if p is None:
            continue   # three points on a line: no plane
        if any(dot(p[0], q[1]) > 1 - 1e-6 and abs(p[1] - q[2]) < 1e-3 for q in planes):
            continue   # the same plane twice
        planes.append((f, p[0], p[1]))
    out: list[Polygon] = []
    for f, n, d in planes:
        poly = _base_winding(n, d)
        for g, m, e in planes:
            if g is f:
                continue
            poly = _clip(poly, m, e)
            if len(poly) < 3:
                break
        verts: list[Vec3] = []
        for v in poly:
            s = (_snap(v[0]), _snap(v[1]), _snap(v[2]))
            if not verts or max(abs(s[k] - verts[-1][k]) for k in range(3)) > 1e-3:
                verts.append(s)
        while len(verts) > 1 and max(abs(verts[0][k] - verts[-1][k]) for k in range(3)) <= 1e-3:
            verts.pop()
        if len(verts) < 3:
            continue
        c = norm(cross(sub(verts[1], verts[0]), sub(verts[2], verts[0])))
        if c is not None and dot(c, n) < 0:
            verts.reverse()
        out.append(Polygon(f, verts, n))
    return out


# Quake's texture projection for the Standard format: [normal, u axis, v axis] (TextureAxisFromPlane)
BASE_AXES = [((0, 0, 1), (1, 0, 0), (0, -1, 0)), ((0, 0, -1), (1, 0, 0), (0, -1, 0)),
             ((1, 0, 0), (0, 1, 0), (0, 0, -1)), ((-1, 0, 0), (0, 1, 0), (0, 0, -1)),
             ((0, 1, 0), (1, 0, 0), (0, 0, -1)), ((0, -1, 0), (1, 0, 0), (0, 0, -1))]


def texture_axes(face: Face) -> tuple[Vec3, Vec3]:
    """The face's U and V axes in map space (unscaled)."""
    if face.valve:
        return face.u[0], face.v[0]
    plane = face_plane(face)
    n = plane[0] if plane else (0.0, 0.0, 1.0)
    best = max(range(6), key=lambda i: (dot(n, BASE_AXES[i][0]), -i))
    u, v = BASE_AXES[best][1], BASE_AXES[best][2]
    if face.rotation:
        a = math.radians(face.rotation)
        s, c = math.sin(a), math.cos(a)
        su = next(i for i in range(3) if u[i])
        sv = next(i for i in range(3) if v[i])

        def rot(vec):
            r = list(vec)
            r[su], r[sv] = c * vec[su] - s * vec[sv], s * vec[su] + c * vec[sv]
            return tuple(r)
        u, v = rot(u), rot(v)
    return u, v


def face_uv(face: Face, p: Vec3, size: tuple[int, int]) -> tuple[float, float]:
    """Texture coordinates (0..1 per texture repeat) of map point `p` on `face` for a texture of `size` pixels:
    dot(p, axis) / scale + offset, over the size."""
    u, v = texture_axes(face)
    w, h = size
    return ((dot(p, u) / face.scale[0] + face.u[1]) / w, (dot(p, v) / face.scale[1] + face.v[1]) / h)


def segment_hits_brush(faces: list[Face], a: Vec3, b: Vec3, eps: float = 0.5) -> bool:
    """True if the segment a-b passes through the brush's inside (more than `eps` units deep: grazing a face or an
    edge doesn't count). The brush is where every plane's dot(n, x) <= d."""
    t0, t1 = 0.0, 1.0
    d_ab = sub(b, a)
    for f in faces:
        p = face_plane(f)
        if p is None:
            continue
        n, d = p
        start = dot(n, a) - (d - eps)       # <= 0: inside this plane (shrunk by eps)
        rate = dot(n, d_ab)
        if abs(rate) < 1e-12:
            if start > 0:
                return False
            continue
        t = -start / rate
        if rate > 0:
            t1 = min(t1, t)
        else:
            t0 = max(t0, t)
        if t0 > t1:
            return False
    return t0 <= t1


def hidden_faces(brushes: list[list[Polygon]], occluder: list[bool], eps: float = 0.05) -> set[tuple[int, int]]:
    """(brush, polygon) indices of faces no one can see: every corner lies in or on another brush that may hide
    (`occluder`), and the face isn't flush with a face of that brush pointing the same way (a flush inlay stays).
    (Bloodpit's frame rate with bots): touching brushes' shared faces and buried faces were drawn and, worse,
    collided with, the collision being built from the drawn mesh. A face covered only by several brushes together is
    kept (the test is per brush)."""
    boxes = []
    planes = []
    for ps in brushes:
        vs = [v for p in ps for v in p.verts]
        boxes.append((tuple(min(v[k] for v in vs) for k in range(3)), tuple(max(v[k] for v in vs) for k in range(3)))
                     if vs else None)
        planes.append([(p.normal, dot(p.normal, p.verts[0])) for p in ps])
    cell = 256.0
    grid: dict[tuple[int, int, int], list[int]] = {}
    for b, box in enumerate(boxes):
        if box is None or not occluder[b]:
            continue
        lo, hi = box
        for x in range(math.floor(lo[0] / cell), math.floor(hi[0] / cell) + 1):
            for y in range(math.floor(lo[1] / cell), math.floor(hi[1] / cell) + 1):
                for z in range(math.floor(lo[2] / cell), math.floor(hi[2] / cell) + 1):
                    grid.setdefault((x, y, z), []).append(b)
    out: set[tuple[int, int]] = set()
    for a, ps in enumerate(brushes):
        for i, p in enumerate(ps):
            c = tuple(sum(v[k] for v in p.verts) / len(p.verts) for k in range(3))
            for b in grid.get(tuple(math.floor(c[k] / cell) for k in range(3)), ()):
                if b == a:
                    continue
                lo, hi = boxes[b]
                if any(v[k] < lo[k] - eps or v[k] > hi[k] + eps for v in p.verts for k in range(3)):
                    continue
                inside = True
                for n, d in planes[b]:
                    far = max(dot(n, v) - d for v in p.verts)
                    if far > eps:
                        inside = False
                        break
                    if far >= -eps and min(dot(n, v) - d for v in p.verts) >= -eps and dot(n, p.normal) > 0:
                        inside = False   # flush with a face of B pointing the same way: both show, keep it
                        break
                if inside:
                    out.add((a, i))
                    break
    return out
