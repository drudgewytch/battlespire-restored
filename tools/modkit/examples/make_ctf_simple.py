"""Writes ctf_simple.map (next to this file): a small symmetric capture-the-flag arena for the modkit, in
TrenchBroom's Valve 220 format. Our own content: brushes, entity keys and the names of the game's textures, no game
bytes. The brushes are exact boxes and wedges, so they are written by this script; open the result in TrenchBroom
to change it by hand (then this script is only the starting point).

Run: python tools/modkit/examples/make_ctf_simple.py   (the .map is committed; a pytest checks they agree)

Layout (map units = cm, Z up; blue west, red east, mirrored in x):
  blue base  x -2048..-1312   the blue flag and the red base at the back, 8 blue starts, a ramp up the north wall
  corridor   x -1280..-544    y -128..128, floor 0      (route 1, the low road)
  walkway    x -1280..-544    y 448..640, floor 192     (route 2, from the ramp's landing)
  middle     x -512..512      a hall 512 high: the walkway crosses it as a balcony on the north wall; a platform
                              with a long sword 160 units off the balcony (a running jump); a small lava pit
  red base / corridor / walkway mirrored east.
"""
from __future__ import annotations

from pathlib import Path

HERE = Path(__file__).resolve().parent
T = 32                                   # wall thickness
JUMP_GAP = 160                           # balcony edge to the sword platform

# textures (the game's own, by BSI name)
BASE_WALL, BASE_FLOOR, CEIL = "WALL84", "FLOR29", "TILE14"
MID_WALL, MID_FLOOR = "WALL59", "FLOR15"
CORR_WALL, CORR_FLOOR = "WALL66", "FLOR24"
WALK_WALL, WOOD_TOP, WOOD_SIDE = "WALL41", "1BRG01", "WOOD01"
PILLAR, PLATFORM, LAVA, LAVA_EDGE = "PILR04", "WALL43", "LAVA00", "SMTH00"
BANNER = {"blue": "FLAG00", "red": "FLAG01"}
TEXTURES = sorted({BASE_WALL, BASE_FLOOR, CEIL, MID_WALL, MID_FLOOR, CORR_WALL, CORR_FLOOR, WALK_WALL, WOOD_TOP,
                   WOOD_SIDE, PILLAR, PLATFORM, LAVA, LAVA_EDGE, *BANNER.values()})

# rooms (interiors)
BASE_X0, BASE_X1 = 1312, 2048            # |x| of a base's inner and outer walls
MID = 512                                # the middle hall: x -512..512, y -640..640
Y0, Y1 = -640, 640
CORR_Y = (-128, 128)
WALK_Y = (448, 640)
WALK_Z = 192
BASE_H, MID_H, CORR_H, WALK_H = 512, 512, 256, 256

# Valve 220 texture axes for a face of outward normal n: (u axis, v axis)
AXES = {"-x": ((0, -1, 0), (0, 0, -1)), "+x": ((0, 1, 0), (0, 0, -1)),
        "-y": ((1, 0, 0), (0, 0, -1)), "+y": ((-1, 0, 0), (0, 0, -1)),
        "-z": ((-1, 0, 0), (0, -1, 0)), "+z": ((1, 0, 0), (0, -1, 0))}


def _n(v) -> str:
    return str(int(v)) if float(v).is_integer() else f"{v:g}"


def face(p1, p2, p3, tex, axes, off=(0, 0), scale=(1, 1)) -> str:
    """One brush face: outward normal (p3 - p1) x (p2 - p1) (brushes.py)."""
    (u, v) = axes
    pts = " ".join("( " + " ".join(_n(c) for c in p) + " )" for p in (p1, p2, p3))
    path = tex if tex.startswith("special/") else f"battlespire/{tex}"   # the special textures are their own set
    return (f"{pts} {path} [ {' '.join(_n(c) for c in u)} {_n(off[0])} ] "
            f"[ {' '.join(_n(c) for c in v)} {_n(off[1])} ] 0 {_n(scale[0])} {_n(scale[1])}")


def box(lo, hi, tex, faces: dict | None = None, voff: float | None = None, scale=None) -> str:
    """An axis-aligned brush. `faces` overrides a side's texture ("-x", "+z"...); wall textures start at the
    brush's bottom (or `voff`), so a texture's foot trim sits on the floor."""
    x0, y0, z0 = lo
    x1, y1, z1 = hi
    f = faces or {}
    vo = z0 if voff is None else voff
    sc = scale or {}

    def t(side):
        return f.get(side, tex)

    def off(side):
        return (0, 0) if side[1] == "z" else (0, vo)
    lines = ["{",
             face((x0, y0, z0), (x0, y0 + 1, z0), (x0, y0, z0 + 1), t("-x"), AXES["-x"], off("-x"), sc.get("-x", (1, 1))),
             face((x0, y0, z0), (x0, y0, z0 + 1), (x0 + 1, y0, z0), t("-y"), AXES["-y"], off("-y"), sc.get("-y", (1, 1))),
             face((x0, y0, z0), (x0 + 1, y0, z0), (x0, y0 + 1, z0), t("-z"), AXES["-z"], off("-z"), sc.get("-z", (1, 1))),
             face((x1, y1, z1), (x1, y1 + 1, z1), (x1 + 1, y1, z1), t("+z"), AXES["+z"], off("+z"), sc.get("+z", (1, 1))),
             face((x1, y1, z1), (x1 + 1, y1, z1), (x1, y1, z1 + 1), t("+y"), AXES["+y"], off("+y"), sc.get("+y", (1, 1))),
             face((x1, y1, z1), (x1, y1, z1 + 1), (x1, y1 + 1, z1), t("+x"), AXES["+x"], off("+x"), sc.get("+x", (1, 1))),
             "}"]
    return "\n".join(lines)


def ramp(xlow, xhigh, y0, y1, h, top, side) -> str:
    """A wedge rising from z 0 at x = xlow to z = h at x = xhigh (either direction), y0..y1 wide."""
    s = 1 if xhigh > xlow else -1
    a, b = min(xlow, xhigh), max(xlow, xhigh)
    lines = ["{",
             # bottom, the two sides, the tall end
             face((a, y0, 0), (a + 1, y0, 0), (a, y0 + 1, 0), side, AXES["-z"]),
             face((a, y0, 0), (a, y0, 1), (a + 1, y0, 0), side, AXES["-y"]),
             face((b, y1, 0), (b + 1, y1, 0), (b, y1, 1), side, AXES["+y"]),
             (face((b, y1, 0), (b, y1, 1), (b, y1 + 1, 0), side, AXES["+x"]) if s > 0 else
              face((a, y0, 0), (a, y0 + 1, 0), (a, y0, 1), side, AXES["-x"])),
             # the slope (its outward normal leans away from the tall end and up)
             (face((xlow, y0, 0), (xlow, y1, 0), (xhigh, y0, h), top, ((0, -1, 0), (-1, 0, 0))) if s > 0 else
              face((xlow, y0, 0), (xhigh, y0, h), (xlow, y1, 0), top, ((0, -1, 0), (1, 0, 0)))),
             "}"]
    return "\n".join(lines)


def wall_x(x0, x1, ya, yb, z0, z1, holes, tex) -> list[str]:
    """A wall across x0..x1 spanning y ya..yb, z z0..z1, with rectangular openings (y0, y1, za, zb)."""
    out = []
    y = ya
    for (h0, h1, za, zb) in sorted(holes):
        if h0 > y:
            out.append(box((x0, y, z0), (x1, h0, z1), tex))
        if za > z0:
            out.append(box((x0, h0, z0), (x1, h1, za), tex))
        if zb < z1:
            out.append(box((x0, h0, zb), (x1, h1, z1), tex, voff=z0))
        y = h1
    if y < yb:
        out.append(box((x0, y, z0), (x1, yb, z1), tex))
    return out


def shell(x0, x1, y0, y1, z0, z1, wall, floor, ceil, holes_w=(), holes_e=(), floor_brushes=None) -> list[str]:
    """A room's floor, ceiling and four walls (outside its interior), with openings in the west and east walls."""
    out = floor_brushes if floor_brushes is not None else [box((x0 - T, y0 - T, z0 - T), (x1 + T, y1 + T, z0), wall,
                                                               {"+z": floor})]
    out = list(out)
    out.append(box((x0 - T, y0 - T, z1), (x1 + T, y1 + T, z1 + T), wall, {"-z": ceil}))
    out += [box((x0 - T, y0 - T, z0), (x1 + T, y0, z1), wall), box((x0 - T, y1, z0), (x1 + T, y1 + T, z1), wall)]
    out += wall_x(x0 - T, x0, y0, y1, z0, z1, holes_w, wall)
    out += wall_x(x1, x1 + T, y0, y1, z0, z1, holes_e, wall)
    return out


def tube(x0, x1, y0, y1, z0, z1, wall, floor, ceil) -> list[str]:
    """A corridor running along x (open ends): floor, ceiling, two side walls."""
    return [box((x0, y0 - T, z0 - T), (x1, y1 + T, z0), wall, {"+z": floor}),
            box((x0, y0 - T, z1), (x1, y1 + T, z1 + T), wall, {"-z": ceil}),
            box((x0, y0 - T, z0), (x1, y0, z1), wall), box((x0, y1, z0), (x1, y1 + T, z1), wall)]


def entity(props: dict, brushes: list[str] | None = None) -> str:
    return "\n".join(["{"] + [f'"{k}" "{v}"' for k, v in props.items()] + (brushes or []) + ["}"])


def point(cls: str, x, y, z, **kw) -> str:
    return entity({"classname": cls, "origin": f"{_n(x)} {_n(y)} {_n(z)}", **kw})


def holes_to() -> list[tuple]:
    """The openings in a room wall towards the corridor and the walkway."""
    return [(CORR_Y[0], CORR_Y[1], 0, CORR_H), (WALK_Y[0], WALK_Y[1], WALK_Z, WALK_Z + WALK_H)]


def base(team: str) -> tuple[list[str], list[str]]:
    """One team's base: brushes and point entities. Blue west (s = -1), red east (s = +1)."""
    s = -1 if team == "blue" else 1
    xi, xo = s * BASE_X0, s * BASE_X1                    # inner (towards the middle) and outer walls
    x0, x1 = min(xi, xo), max(xi, xo)
    holes = holes_to()
    b = shell(x0, x1, Y0, Y1, 0, BASE_H, BASE_WALL, BASE_FLOOR, CEIL,
              holes_w=holes if s > 0 else (), holes_e=holes if s < 0 else ())
    # the ramp up the north wall to the walkway (448 long, 192 up), then a landing to the walkway's opening
    land = s * (BASE_X0 + 128)
    b.append(ramp(s * (BASE_X0 + 576), land, WALK_Y[0], WALK_Y[1], WALK_Z, WOOD_TOP, BASE_WALL))
    b.append(box((min(land, xi), WALK_Y[0], 0), (max(land, xi), WALK_Y[1], WALK_Z), BASE_WALL, {"+z": WOOD_TOP}))
    # the team's banner on the back wall, over the flag
    bx = xo - s * 8
    b.append(box((min(bx, xo), -96, 128), (max(bx, xo), 96, 384), BASE_WALL,
                 {"+x" if s < 0 else "-x": BANNER[team]}, voff=128,
                 scale={"+x" if s < 0 else "-x": (3, 8)}))
    flag_x = s * 1856
    other = "red" if team == "blue" else "blue"
    ents = [point(f"ctf_flag_{team}", flag_x, 0, 0), point(f"ctf_base_{other}", flag_x, -256, 0)]
    start_cls = "info_player_blue" if team == "blue" else "info_player_red"
    for i in range(8):
        ents.append(point(start_cls, s * (1472 + 128 * (i // 4)), -480 + 128 * (i % 4), 48, angle="0" if s < 0 else "180"))
    ents += [point("info_player_respawn", s * 1600, 256, 48), point("info_player_respawn", s * 1952, -480, 48)]
    ents += [point("light", s * 1700, 0, 400, radius="900", brightness="55"),
             point("light", flag_x, 0, 160, radius="400", brightness="40"),
             point("light", s * 1600, 544, 360, radius="500", brightness="40")]
    ents += [point("item_world", s * 1984, 480, 16, potion="21"),          # a healing potion in the back corner
             point("item_world", s * 1984, -560, 16, potion="40")]         # spell points
    return b, ents


def middle() -> tuple[list[str], list[str]]:
    holes = holes_to()
    # the floor round the lava pit (x -160..160, y -480..-288, 24 deep: a step out of it is under 29)
    px0, px1, py0, py1, pit_z = -160, 160, -480, -288, -24
    fl = [box((-MID - T, Y0 - T, -T), (px0, Y1 + T, 0), MID_WALL, {"+z": MID_FLOOR, "+x": LAVA_EDGE}),
          box((px1, Y0 - T, -T), (MID + T, Y1 + T, 0), MID_WALL, {"+z": MID_FLOOR, "-x": LAVA_EDGE}),
          box((px0, Y0 - T, -T), (px1, py0, 0), MID_WALL, {"+z": MID_FLOOR, "+y": LAVA_EDGE}),
          box((px0, py1, -T), (px1, Y1 + T, 0), MID_WALL, {"+z": MID_FLOOR, "-y": LAVA_EDGE}),
          box((px0, py0, pit_z - T), (px1, py1, pit_z), LAVA_EDGE, {"+z": LAVA})]
    b = shell(-MID, MID, Y0, Y1, 0, MID_H, MID_WALL, MID_FLOOR, CEIL, holes_w=holes, holes_e=holes, floor_brushes=fl)
    # the balcony: the walkway across the hall's north side
    b.append(box((-MID, WALK_Y[0], WALK_Z - T), (MID, WALK_Y[1], WALK_Z), WOOD_SIDE, {"+z": WOOD_TOP}))
    # the sword platform: JUMP_GAP off the balcony's edge, as high
    py = WALK_Y[0] - JUMP_GAP
    b.append(box((-96, py - 160, 0), (96, py, WALK_Z), PLATFORM, {"+z": MID_FLOOR}))
    # four pillars
    for x in (-320, 320):
        for y in (-160, 224):
            b.append(box((x - 32, y - 32, 0), (x + 32, y + 32, MID_H), PILLAR))
    ents = [point("item_world", 0, py - 80, WALK_Z + 16, item="2"),              # a long sword on the platform
            point("item_world", 0, -560, 16, potion="21"),
            point("item_world", -448, 544, WALK_Z + 16, item="8"), point("item_world", 448, 544, WALK_Z + 16, item="8"),
            point("item_world", -416, 544, WALK_Z + 16, item="22"), point("item_world", 416, 544, WALK_Z + 16, item="22"),
            point("info_player_respawn", -400, 0, 48), point("info_player_respawn", 400, 0, 48),
            point("light", 0, 0, 440, radius="1100", brightness="50"),
            point("light", 0, -384, 96, radius="400", brightness="60"),
            point("light", 0, 544, 400, radius="700", brightness="40")]
    return b, ents


def routes() -> tuple[list[str], list[str]]:
    b: list[str] = []
    ents: list[str] = []
    for s in (-1, 1):
        a, c = sorted((s * (BASE_X0 - T), s * (MID + T)))
        b += tube(a, c, CORR_Y[0], CORR_Y[1], 0, CORR_H, CORR_WALL, CORR_FLOOR, CEIL)
        b += tube(a, c, WALK_Y[0], WALK_Y[1], WALK_Z, WALK_Z + WALK_H, WALK_WALL, WOOD_TOP, CEIL)
        mid = (a + c) / 2
        ents += [point("light", mid, 0, 200, radius="500", brightness="40"),
                 point("light", mid, 544, WALK_Z + 200, radius="500", brightness="40")]
    return b, ents


def build_map() -> str:
    world: list[str] = []
    ents: list[str] = []
    for part in (base("blue"), base("red"), middle(), routes()):
        world += part[0]
        ents += part[1]
    ws = entity({"classname": "worldspawn", "mapversion": "220", "title": "Simple Flags", "mode": "C", "code": "CTFS",
                 "far": "6000"}, world)
    return "// Game: Battlespire\n// Format: Valve\n" + "\n".join([ws] + ents) + "\n"


def main() -> None:
    (HERE / "ctf_simple.map").write_text(build_map())


if __name__ == "__main__":
    main()
