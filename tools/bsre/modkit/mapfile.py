"""A map is a list of entities in braces; each holds "key" "value" pairs and brushes (in braces); a brush is a list of
faces. A face is three points on its plane, a texture name and its texture alignment: Standard: ( x y z) ( x y z) (
x y z) TEXTURE xoff yoff rotation xscale yscale Valve 220: ( x y z) ( x y z) ( x y z) TEXTURE [ ux uy uz uoff ] [ vx
vy vz voff ] rotation xscale yscale Extra trailing numbers (Quake 2 surface flags) are ignored. `//` starts a
comment outside quotes.
"""
from __future__ import annotations

from dataclasses import dataclass, field

Vec3 = tuple[float, float, float]


@dataclass
class Face:
    points: tuple[Vec3, Vec3, Vec3]
    texture: str
    u: tuple[Vec3 | None, float]       # (axis, offset); axis None in the Standard format
    v: tuple[Vec3 | None, float]
    rotation: float = 0.0
    scale: tuple[float, float] = (1.0, 1.0)
    valve: bool = False
    line: int = 0


@dataclass
class Entity:
    props: dict[str, str] = field(default_factory=dict)
    brushes: list[list[Face]] = field(default_factory=list)
    line: int = 0


class MapError(ValueError):
    pass


def _tokens(text: str):
    """(token, line) pairs: quoted strings come back with their quotes so keys and values can be told apart."""
    i, n, line = 0, len(text), 1
    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
        elif c.isspace():
            i += 1
        elif c == "/" and text.startswith("//", i):
            while i < n and text[i] != "\n":
                i += 1
        elif c == '"':
            j = text.find('"', i + 1)
            if j < 0:
                raise MapError(f"line {line}: unterminated quote")
            tok = text[i:j + 1]
            yield tok, line
            line += tok.count("\n")
            i = j + 1
        elif c in "{}()[]":
            yield c, line
            i += 1
        else:
            j = i
            while j < n and not text[j].isspace() and text[j] not in "{}()[]\"":
                j += 1
            yield text[i:j], line
            i = j


def parse_map(text: str) -> list[Entity]:
    toks = list(_tokens(text))
    pos = 0

    def take() -> tuple[str, int]:
        nonlocal pos
        if pos >= len(toks):
            raise MapError("unexpected end of the map")
        pos += 1
        return toks[pos - 1]

    def num() -> float:
        t, ln = take()
        try:
            return float(t)
        except ValueError:
            raise MapError(f"line {ln}: a number expected, got {t!r}") from None

    def point() -> Vec3:
        t, ln = take()
        if t != "(":
            raise MapError(f"line {ln}: '(' expected, got {t!r}")
        p = (num(), num(), num())
        t, ln = take()
        if t != ")":
            raise MapError(f"line {ln}: ')' expected, got {t!r}")
        return p

    def axis() -> tuple[Vec3, float]:
        take()
        a = (num(), num(), num())
        off = num()
        t, ln = take()
        if t != "]":
            raise MapError(f"line {ln}: ']' expected, got {t!r}")
        return a, off

    def face(ln: int) -> Face:
        pts = (point(), point(), point())
        tex, _ = take()
        tex = tex.strip('"')
        if toks[pos][0] == "[":
            u, v = axis(), axis()
            rot, sx, sy = num(), num(), num()
            f = Face(pts, tex, u, v, rot, (sx or 1.0, sy or 1.0), True, ln)
        else:
            xo, yo, rot, sx, sy = num(), num(), num(), num(), num()
            f = Face(pts, tex, (None, xo), (None, yo), rot, (sx or 1.0, sy or 1.0), False, ln)
        while pos < len(toks) and toks[pos][0] not in ("(", "}"):   # Quake 2 surface content / flags / value
            take()
        return f

    ents: list[Entity] = []
    while pos < len(toks):
        t, ln = take()
        if t != "{":
            raise MapError(f"line {ln}: '{{' expected, got {t!r}")
        ent = Entity(line=ln)
        while True:
            t, ln = take()
            if t == "}":
                break
            if t.startswith('"'):
                v, _ = take()
                ent.props[t[1:-1]] = v[1:-1] if v.startswith('"') else v
            elif t == "{":
                brush: list[Face] = []
                while True:
                    if toks[pos][0] == "}":
                        take()
                        break
                    brush.append(face(toks[pos][1]))
                ent.brushes.append(brush)
            else:
                raise MapError(f"line {ln}: unexpected {t!r}")
        ents.append(ent)
    return ents
