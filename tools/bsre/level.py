"""Battlespire levels as placed objects, lights and viewpoints (built on bs6.parse_bs6).

Layout (verified on the GOG release): GNRL OBJS: LFIL = list of model names (no extension, live in 3D.BSA as
NAME.3D)
          OBJD x N: IDNB (object id), IDFI (index into LFIL), POSI (world position)
                    ANGS (rotation), SELE, optional STRU / LINK / CTRL sub-records
    LITS: LITD x N: IDNB, IDTY, POSI, RADI, BRIT, SELE
    VIEW x N: IDNB, IDTY, POSI, ANGS, AMBI   (viewpoints / start positions)
    FLAS: FLAD x N: IDNB, FILN, POSI, ...    (flats / sprites / markers)

World transform for one object (see place()): world = Rz(a2). Rx(a0). Ry(-a1). (model_point / 256) + POSI Angles are
2048 units per full turn. Model points are 24.8 fixed point; POSI is whole units. The rotation order/signs were
picked by maximising shared vertices between neighbouring pieces across 9 levels; scale 1/256 and 2048/turn are
decisive, order/sign less so. XnGine is Y-down. to_godot() maps (x, y, z) -> (x, -y, -z): a 180 degree turn about X,
so handedness and face winding are preserved.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field
from decimal import Context, Decimal
from functools import lru_cache

from .bs6 import parse_bs6

MODEL_FIXED = 256.0          # model coordinates are 24.8 fixed point
ANGLE_UNITS = 2048.0         # per full turn
METRES_PER_UNIT = 1 / 100.0  # GUESS until checked in the viewer (door ~2.7 m tall)


@dataclass
class Placed:
    id: int
    model: str
    pos: tuple[int, int, int]
    angles: tuple[int, int, int]
    sele: int = 0
    extra: list = field(default_factory=list)  # raw STRU/LINK/CTRL sub-trees


@dataclass
class Light:
    id: int
    kind: int
    pos: tuple[int, int, int]
    radius: int
    brightness: int


@dataclass
class View:
    id: int
    kind: int
    pos: tuple[int, int, int]
    angles: tuple[int, int, int]
    ambient: int


@dataclass
class Level:
    models: list[str]
    objects: list[Placed]
    lights: list[Light]
    views: list[View]
    flats: list[dict]
    tree: list[dict]


def _fields(node: dict) -> dict:
    out: dict = {}
    for c in node.get("children", []):
        out.setdefault(c["tag"], c.get("value", c))
    return out


def load_level(raw: bytes) -> Level:
    tree = parse_bs6(raw)
    gnrl = next((n for n in tree if n["tag"] == "GNRL"), None)
    if gnrl is None:
        raise ValueError("no GNRL group")
    top = gnrl["children"]
    models: list[str] = []
    objects: list[Placed] = []
    lights: list[Light] = []
    views: list[View] = []
    flats: list[dict] = []
    for g in top:
        if g["tag"] == "OBJS":
            for c in g["children"]:
                if c["tag"] == "LFIL":
                    models = c["value"]
            for c in g["children"]:
                if c["tag"] != "OBJD":
                    continue
                f = _fields(c)
                extra = [x for x in c["children"] if x["tag"] in ("STRU", "LINK", "CTRL")]
                # Steam's DMSC (and its BACKUP copy) is an older revision whose LFIL has 23 names, one object still
                # asking for the 24th (GOG's list ends with scgrate): a model past the list is a missing model
                i = f["IDFI"]
                model = models[i] if 0 <= i < len(models) else f"missing_model_{i}"
                objects.append(Placed(f.get("IDNB", -1), model, tuple(f["POSI"]),
                                      tuple(f.get("ANGS", (0, 0, 0))), f.get("SELE", 0), extra))
        elif g["tag"] == "LITS":
            for c in g["children"]:
                if c["tag"] == "LITD":
                    f = _fields(c)
                    lights.append(Light(f.get("IDNB", -1), f.get("IDTY", 0), tuple(f["POSI"]),
                                        f.get("RADI", 0), f.get("BRIT", 0)))
        elif g["tag"] == "VIEW":
            f = _fields(g)
            views.append(View(f.get("IDNB", -1), f.get("IDTY", 0), tuple(f["POSI"]),
                              tuple(f.get("ANGS", (0, 0, 0))), f.get("AMBI", 0)))
        elif g["tag"] == "FLAS":
            for c in g["children"]:
                if c["tag"] == "FLAD":
                    f = _fields(c)
                    extra = [x for x in c["children"] if x["tag"] in ("STRU", "LINK", "CTRL")]
                    flats.append({"id": f.get("IDNB"), "file": f.get("FILN"), "pos": f.get("POSI"), "extra": extra})
    return Level(models, objects, lights, views, flats, tree)


# ---------- transforms (plain lists, no numpy needed) ----------

Mat3 = list[list[float]]


_PI = Decimal("3.14159265358979323846264338327950288419716939937510582097494459")


@lru_cache(maxsize=None)
def _first_quadrant(r: int) -> tuple[float, float]:
    """cos, sin of r / 2048 of a turn (0 <= r < 512), correctly rounded: a 40-digit series, not the C library."""
    ctx = Context(prec=40)
    x = ctx.divide(ctx.multiply(Decimal(r) * 2, _PI), Decimal(2048))
    c = s = Decimal(0)
    term = Decimal(1)
    n = 0
    while n < 4 or abs(term) > Decimal("1e-45"):
        if n % 4 == 0:
            c = ctx.add(c, term)
        elif n % 4 == 1:
            s = ctx.add(s, term)
        elif n % 4 == 2:
            c = ctx.subtract(c, term)
        else:
            s = ctx.subtract(s, term)
        n += 1
        term = ctx.divide(ctx.multiply(term, x), Decimal(n))
    return float(c), float(s)


def cos_sin_units(units: int) -> tuple[float, float]:
    """cos, sin of an XnGine angle (ANGLE_UNITS per turn), the same bits on every system. math.sin / math.cos come from
    the C library and differ in the last bit between Windows and Linux, which made the converted levels' content
    hashes differ and a Windows player's join to a Linux server fail."""
    k = int(units) % 2048
    c, s = _first_quadrant(k % 512)
    q = k // 512
    if q == 1:
        c, s = -s, c
    elif q == 2:
        c, s = -c, -s
    elif q == 3:
        c, s = s, -c
    return c + 0.0, s + 0.0   # + 0.0: never a -0.0


def _rx(a: int) -> Mat3:
    c, s = cos_sin_units(a)
    return [[1, 0, 0], [0, c, -s], [0, s, c]]


def _ry(a: int) -> Mat3:
    c, s = cos_sin_units(a)
    return [[c, 0, s], [0, 1, 0], [-s, 0, c]]


def _rz(a: int) -> Mat3:
    c, s = cos_sin_units(a)
    return [[c, -s, 0], [s, c, 0], [0, 0, 1]]


def matmul(a: Mat3, b: Mat3) -> Mat3:
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


def rotation(angles: tuple[int, int, int]) -> Mat3:
    """XnGine-space rotation for an object's ANGS."""
    assert ANGLE_UNITS == 2048.0   # cos_sin_units' table
    return matmul(_rz(int(angles[2])), matmul(_rx(int(angles[0])), _ry(-int(angles[1]))))


GODOT_AXES: Mat3 = [[1, 0, 0], [0, -1, 0], [0, 0, -1]]  # XnGine -> Godot (own inverse)


def to_godot_point(p, scale: float = METRES_PER_UNIT) -> tuple[float, float, float]:
    return (p[0] * scale, -p[1] * scale, -p[2] * scale)


def godot_rotation(angles: tuple[int, int, int]) -> Mat3:
    """Same rotation expressed in Godot axes: C. R. C (C is its own inverse)."""
    return matmul(GODOT_AXES, matmul(rotation(angles), GODOT_AXES))
