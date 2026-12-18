"""Output, in one folder (8a's map catalogue reads it from user://mods/maps/<folder>/): manifest.json {"format":
"bs-map", "version": 1, "file", "title", "mode", "code", "play", "modkit": 1, "map"
                   "uses": [...]}   (uses_for: a D map with red starts lists "team" too)
                   "listed": false when worldspawn has listed 0 (not in the host lists; --level and Launch still open it)
  <FILE>.glb      the brush geometry: one node per object ("obj<id>_<MODEL>"), one primitive per texture, material
                  "tex_<code>" (code = the BSI name packed as the game packs it, R11-6); no images (R11-4)
  <FILE>.json     the level json the port already reads (objects, flats, lights, materials, lighting) plus
                  "modkit": 1, "monsters" (the shape of build/monsters/<LEVEL>.json) and objects with "model_ref"
                  (original models instanced at load from the player's converted models)
  <NAME>.glb/.json one pair per func_interior (R11-28): the interior's own geometry, objects, flats and lights,
                  loaded by interiors.gd from the map's folder; ids are the interior's own (the game adds ID_STEP)
Units: 1 map unit = 1 world unit; map (x, y, z) -> Godot (x, z, -y) / 100; an XnGine delta is (x, -z, y) (R11-2).
"""
from __future__ import annotations

import hashlib
import json
import math
import re
from dataclasses import dataclass, field
from pathlib import Path

from ..export_level import GlbBuilder
from ..textures import encode_name
from .brushes import Polygon, brush_polygons, face_uv, hidden_faces, segment_hits_brush
from .mapfile import Entity, Face, parse_map

MPU = 0.01
AMBIENT_CAP = 16128
USE, STEP, TOUCH, MOVER, ROTATOR, RELAY = 16, 5, 0, 261, 0x200, 0x95
SPECIAL = {"special/clip": "clip", "special/trigger": "clip", "special/skip": "skip", "special/origin": "origin",
           "special/water": "skip", "special/blood": "skip",   # the water's editor colours: never drawn
           "special/sky": "sky"}   # drawn as the level's sky (game: sky_face.gd), hiding what is behind; solid
CLIP_MATERIAL = "modkit_clip"
SKY_MATERIAL = "modkit_sky"
PLAIN_SIZE = (128, 128)
GROUPS = {"func_group", "func_detail"}
BRUSH_CLASSES = {"worldspawn", "func_group", "func_detail", "func_wall", "func_door", "func_plat", "func_button",
                 "func_rotating", "func_heal", "trigger_touch", "trigger_step", "func_water", "func_interior",
                 "func_interior_door", "func_plaque", "func_riddle"}
POINT_CLASSES = {"info_player_start", "info_player_blue", "info_player_red", "info_player_respawn", "monster_spawn",
                 "item_world", "prop_model", "ctf_flag_red", "ctf_flag_blue", "ctf_base_red", "ctf_base_blue",
                 "light", "misc_flat", "trigger_delay", "info_teleport_destination", "info_interior_destination",
                 "sigil", "item_book", "path_node"}
START_FLATS = {"info_player_start": "start", "info_player_blue": "bstart", "info_player_red": "rstart",
               "info_player_respawn": "restart"}
CTF_MODELS = {"ctf_flag_red": "rflag", "ctf_flag_blue": "bflag", "ctf_base_red": "rbase", "ctf_base_blue": "bbase"}
CTF_ANGS = {"rflag": [0, 0, 0], "bflag": [0, 0, 0], "rbase": [512, 0, 0], "bbase": [512, 0, 0]}
# a machine without a `sound` key (doors silent): the original levels' usual sound for its kind (the use doors and
# step lifts mostly 42, the switches 60 / 72 / 42; 60 is the short click). "sound" "0" is silent.
DEFAULT_SOUNDS = {"func_door": 42, "func_plat": 42, "func_button": 60}
BASE_SOUND = 207          # the original flag maps' bases: a use controller and sound 207
ITEM_BOX = 12.0           # half size of an item's hidden pick box, in map units
MODES = ("N", "D", "C")
NO_WATER = 10000          # water.gd NONE: no water (code 0x22F92)
ID_STEP = 100000          # interiors.gd: an interior's ids are moved up by this per interior (its place in the list)
DEST_SKIP = {0, 666}      # interiors.gd START_INDICES: destination numbers that are the player's start
FOGS = {"grey": "444", "gray": "444", "black": "555", "blue": "666"}   # the HAZE tables (row 0 = the fog colour)
SKY_HEIGHT = 600          # the original's sky planes are 400-600 units up (LEVELS.TXT)
INSIDE_HAZE = {"black": 0, "grey": 1, "gray": 1}   # a door record's haze: 0 = HAZE.555, else HAZE.444 (0x11181)
TEXT_BASE = 900000        # mod text records (plaques, riddles) are numbered from here (RSC ids are far lower)
BOOK_BASE = 5000          # mod books from 5001 (original books are under 1000; 10000+ are spell scrolls)
NODE_RANGE = 512          # path_node: auto links reach this far (map units) in plain sight
NODE_EYE = 32             # the sight line between two nodes runs this far above them
ARROWS = 22   # items.gd ARROWS
RANDOM_KINDS = ("potion", "armour", "arrows", "scroll", "any")
RANDOM_ALL = ("weapon", "magic") + RANDOM_KINDS
RANDOM_ALIASES = {"armor": "armour"}
SIGIL_AMULET = 9001       # sigils.gd FIRST_ID: the amulet for letter n is item 31 with id 9001 + n
ZONE_NAME = re.compile(r"[A-Z0-9_]{1,8}")


@dataclass
class Result:
    errors: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)
    meta: dict = field(default_factory=dict)
    manifest: dict = field(default_factory=dict)
    out_dir: Path | None = None


# ---------- orientation as TrenchBroom shows it (model previews) ----------
_Q = [[1, 0, 0], [0, 0, -1], [0, 1, 0]]   # Godot axes -> map axes (z up); its transpose goes back
_C = [[1, 0, 0], [0, -1, 0], [0, 0, -1]]  # Godot <-> XnGine axes (its own inverse)


def _mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


def _t(a):
    return [list(r) for r in zip(*a)]


def map_rotation(pitch: float, yaw: float, roll: float):
    """TrenchBroom's `angles` (pitch yaw roll, degrees) as a rotation in map axes: yaw about z (counter-clockwise
    seen from above), then pitch about y, roll about x (applied roll first)."""
    p, y, r = (math.radians(v) for v in (pitch, yaw, roll))
    rz = [[math.cos(y), -math.sin(y), 0], [math.sin(y), math.cos(y), 0], [0, 0, 1]]
    ry = [[math.cos(p), 0, math.sin(p)], [0, 1, 0], [-math.sin(p), 0, math.cos(p)]]
    rx = [[1, 0, 0], [0, math.cos(r), -math.sin(r)], [0, math.sin(r), math.cos(r)]]
    return _mul(rz, _mul(ry, rx))


_POSES: dict = {}


def natural_poses(build) -> dict[str, list[int]]:
    """Each model's usual pose in the original levels (models stand as they do there): the pose (angs 0 and 2,
    the yaw left at 0) its placements use most, from the converted levels' GLB nodes. Models never placed: none."""
    import struct
    from collections import Counter, defaultdict
    if build is None:
        return {}
    key = str(Path(build).resolve())
    if key not in _POSES:
        per: dict = defaultdict(Counter)
        for f in sorted((Path(build) / "levels").glob("*.glb")):
            try:
                data = f.read_bytes()
                n = struct.unpack_from("<I", data, 12)[0]
                for nd in json.loads(data[20:20 + n]).get("nodes", []):
                    e = nd.get("extras", {})
                    if "model" in e and "angs" in e:
                        per[str(e["model"]).upper()][(int(e["angs"][0]), int(e["angs"][2]))] += 1
            except (OSError, ValueError, KeyError, struct.error):
                continue
        _POSES[key] = {m: [c.most_common(1)[0][0][0], 0, c.most_common(1)[0][0][1]] for m, c in per.items()}
    return _POSES[key]


def natural_pose(build, model: str) -> list[int]:
    return list(natural_poses(build).get(model.upper(), [0, 0, 0]))


def editor_angs(angles, angle, default: list[int]) -> list[int]:
    """The game's angs (2048 a turn) for a model shown in TrenchBroom in its default pose (`default` angs) turned by
    `angles` (pitch, yaw, roll) or, without them, `angle` (yaw): the pose the editor's preview shows."""
    from ..level import godot_rotation
    if angles is None and angle is None:
        return list(default)
    turn = map_rotation(*angles) if angles is not None else map_rotation(0, angle, 0)
    base = _mul(_mul(_Q, godot_rotation(tuple(default))), _t(_Q))      # the default pose in map axes
    m = _mul(_C, _mul(_mul(_mul(_t(_Q), _mul(turn, base)), _Q), _C))     # back to XnGine axes
    # level.rotation: Rz(c). Rx(a). Ry(-b); Rz leaves the third row alone: [-cos a sin B, sin a, cos a cos B], B = -b
    a = math.asin(max(-1.0, min(1.0, m[2][1])))
    big_b = math.atan2(-m[2][0], m[2][2]) if abs(math.cos(a)) > 1e-6 else 0.0
    ca, sa, cb, sb = math.cos(a), math.sin(a), math.cos(big_b), math.sin(big_b)
    n = [[cb, 0, sb], [sa * sb, ca, -sa * cb], [-ca * sb, sa, ca * cb]]   # Rx(a). Ry(B)
    rz = _mul(m, _t(n))
    c = math.atan2(rz[1][0], rz[0][0])
    k = 2048 / (2 * math.pi)
    return [round(a * k) % 2048, round(-big_b * k) % 2048, round(c * k) % 2048]


def gpos(p) -> list[float]:
    """A map point as a Godot position in metres."""
    return [round(p[0] * MPU, 5) + 0.0, round(p[2] * MPU, 5) + 0.0, round(-p[1] * MPU, 5) + 0.0]


def xn_delta(d) -> list[int]:
    """A map-space move as the XnGine delta a mover stores (R11-2)."""
    return [int(round(d[0])), int(round(-d[2])), int(round(d[1]))]


def _vec(s: str, default=None):
    try:
        v = [float(x) for x in s.split()]
        return v if len(v) == 3 else default
    except (AttributeError, ValueError):
        return default


def _int(props: dict, key: str, default: int) -> int:
    try:
        return int(float(props.get(key, default)))
    except ValueError:
        return default


def _parse_colour(value: str) -> list[float] | None:
    """[r, g, b] in 0-1 from "#rrggbb" / "rrggbb", or three numbers: 0-1 floats, or 0-255 when any is above 1."""
    v = value.strip()
    hexv = v[1:] if v.startswith("#") else v
    if len(hexv) == 6 and all(c in "0123456789abcdefABCDEF" for c in hexv) and (v.startswith("#") or " " not in v):
        return [round(int(hexv[i:i + 2], 16) / 255.0, 6) for i in (0, 2, 4)]
    try:
        parts = [float(x) for x in v.split()]
    except ValueError:
        return None
    if len(parts) != 3 or any(p < 0 or p > 255 for p in parts):
        return None
    scale = 255.0 if any(p > 1 for p in parts) else 1.0
    return [round(p / scale, 6) for p in parts]


def bsi_of(texture: str) -> str:
    """The BSI name a face texture names: the last path part, upper case."""
    return texture.replace("\\", "/").rsplit("/", 1)[-1].upper()


@dataclass
class Zone:
    """The main level ("") or one interior: its own glb, objects, flats, lights and materials (R11-28)."""
    name: str
    offset: int
    glb: GlbBuilder
    root: int
    geo: int
    ent: Entity | None = None
    bounds: tuple | None = None          # (lo, hi) in map units: entities inside belong to the interior
    mat_index: dict = field(default_factory=dict)
    materials: dict = field(default_factory=dict)
    objects: list = field(default_factory=list)
    flats: list = field(default_factory=list)
    lights: list = field(default_factory=list)
    water: int = NO_WATER
    light: int = 63                      # a door record's light (ambient / 256)
    haze: int = 0                        # a door record's haze (0: HAZE.555, else HAZE.444)
    next_id: int = 1


class Data:
    """The player's converted data the compiler looks names up in (optional: without it names must be numbers)."""

    def __init__(self, build: Path | None) -> None:
        self.build = Path(build) if build else None
        self.sizes: dict[str, tuple[int, int] | None] = {}
        self.creatures: dict[str, int] = {}
        self.items: dict[str, int] = {}
        if self.build:
            for path, target in ((self.build / "monsters" / "creatures.json", self.creatures),
                                 (self.build / "items" / "items.json", self.items)):
                if path.is_file():
                    js = json.loads(path.read_text())
                    rows = js if isinstance(js, list) else js.get("templates", [])
                    for i, r in enumerate(rows):
                        target.setdefault(str(r.get("name", "")).lower(), int(r.get("index", i)))
        self.skies: set[str] | None = None   # the converted sky images (levels/sky/sky.json), None without data
        sky = self.build / "levels" / "sky" / "sky.json" if self.build else None
        if sky is not None and sky.is_file():
            self.skies = {str(k).upper() for k in json.loads(sky.read_text())}

    def texture_size(self, bsi: str) -> tuple[int, int] | None:
        if bsi not in self.sizes:
            self.sizes[bsi] = None
            if self.build:
                p = self.build / "levels" / "textures" / f"{bsi}.shade.json"
                if p.is_file():
                    s = json.loads(p.read_text())
                    self.sizes[bsi] = (int(s["width"]), int(s["height"]))
        return self.sizes[bsi]

    def has_model(self, name: str) -> bool | None:
        return (self.build / "models" / f"{name.upper()}.glb").is_file() if self.build else None

    def has_sound(self, sound: int) -> bool | None:
        """The converted sounds have this id (build/sounds/sounds.json); None without them."""
        if not hasattr(self, "_sounds"):
            p = self.build / "sounds" / "sounds.json" if self.build else None
            self._sounds = {str(k) for k in json.loads(p.read_text())} if p is not None and p.is_file() else None
        return None if self._sounds is None else str(sound) in self._sounds


def _lookup(value: str, table: dict[str, int], what: str, count: int | None = None) -> int:
    v = value.strip()
    if re.fullmatch(r"-?\d+", v):
        n = int(v)
        if count is not None and not 0 <= n < count:
            raise ValueError(f"{what} {n} is out of range (0-{count - 1})")
        return n
    if v.lower() in table:
        return table[v.lower()]
    if not table:
        raise ValueError(f"{what} {v!r}: names need the converted data (--build); use its number")
    raise ValueError(f"no {what} named {v!r}")


class Compiler:
    def __init__(self, ents: list[Entity], data: Data, stem: str, source: str, base_dir: Path | None = None) -> None:
        self.ents = ents
        self.data = data
        self.stem = stem
        self.source = source
        self.base_dir = base_dir                 # where text_file paths start (the .map's folder)
        self.res = Result()
        self.main = self.new_zone("", 0)
        self.zones: list[Zone] = [self.main]     # the main level, then the interiors in map order
        self.zone_of: dict[int, Zone] = {}       # entity index -> its zone
        self.use_zone(self.main)
        self.spawns: list[dict] = []
        self.interior_spawns: list[dict] = []
        self.names: dict[str, list[int]] = {}    # targetname -> final ids (an interior's offset added)
        self.ids: dict[int, int] = {}            # entity index -> its id in its zone's files
        self.final: dict[int, int] = {}          # entity index -> its id in the game (ids + the zone's offset)
        self.by_final: dict[int, int] = {}       # final id -> entity index
        self.dest: dict[int, int] = {}           # info_interior_destination entity index -> its destination number
        self.texts: dict[str, list[str]] = {}    # mod text records (plaques, riddles): id -> [text]
        self.books: dict[str, str] = {}          # mod books: id -> text
        self.nodes: list[dict] = []
        self.polys: dict[int, tuple[list[Polygon], list[float] | None]] = {}
        self.hidden_faces = 0
        self.first_door: dict[str, int] = {}     # interior -> the final id of the first door into it
        self.faces = self.textured = 0

    # ---------- zones ----------
    def new_zone(self, name: str, offset: int, ent: Entity | None = None) -> Zone:
        glb = GlbBuilder(None)
        root = glb.add_node({"name": name or self.stem})
        geo = glb.add_node({"name": "geometry"}, root)
        return Zone(name, offset, glb, root, geo, ent)

    def use_zone(self, z: Zone) -> None:
        """Make `z` the zone the entity methods write into."""
        self.zone = z
        self.glb, self.geo, self.mat_index, self.materials = z.glb, z.geo, z.mat_index, z.materials
        self.objects, self.flats, self.lights = z.objects, z.flats, z.lights

    # ---------- helpers ----------
    def err(self, ent: Entity, msg: str) -> None:
        self.res.errors.append(f"line {ent.line}: {ent.props.get('classname', '?')}: {msg}")

    def warn(self, ent: Entity | None, msg: str) -> None:
        self.res.warnings.append(f"line {ent.line}: {ent.props.get('classname', '?')}: {msg}" if ent else msg)

    def material(self, texture: str, ent: Entity) -> tuple[int, tuple[int, int]]:
        kind = SPECIAL.get(texture.lower())
        if kind == "clip":
            key = CLIP_MATERIAL
        elif kind == "sky":
            key = SKY_MATERIAL
        elif texture.lower() in ("", "__tb_empty"):
            key = "modkit_untextured"
        else:
            key = f"tex_{encode_name(bsi_of(texture))}"
        size = PLAIN_SIZE
        if key.startswith("tex_"):
            bsi = bsi_of(texture)
            size = self.data.texture_size(bsi) or PLAIN_SIZE
            if self.data.build and self.data.texture_size(bsi) is None:
                self.warn(ent, f"texture {bsi} is not in the converted level textures (drawn only with a mod PNG)")
            if len(bsi) > 6 or not re.fullmatch(r"[0-9A-Z~_#%]+", bsi):
                self.warn(ent, f"texture {bsi}: the game's texture codes hold at most 6 letters, digits or ~_#%")
        if key not in self.mat_index:
            g = self.glb.gltf
            pbr = {"metallicFactor": 0.0, "roughnessFactor": 1.0}
            mat: dict = {"name": key, "pbrMetallicRoughness": pbr}
            if key == CLIP_MATERIAL:
                pbr["baseColorFactor"] = [1.0, 0.5, 0.0, 0.0]
                mat["alphaMode"] = "BLEND"
            elif key == SKY_MATERIAL:   # the game puts its sky material on these faces (mod_level.gd)
                pbr["baseColorFactor"] = [0.35, 0.55, 0.9, 1.0]
                mat["extras"] = {"sky": True}
            elif key == "modkit_untextured":
                pbr["baseColorFactor"] = [0.5, 0.5, 0.5, 1.0]
            else:
                bsi = bsi_of(texture)
                pbr["baseColorFactor"] = [0.6, 0.6, 0.6, 1.0]
                mat["extras"] = {"texture_id": encode_name(bsi), "bsi": bsi}
                self.materials[key] = {"bsi": bsi, "frame": 0}
            g["materials"].append(mat)
            self.mat_index[key] = len(g["materials"]) - 1
        return self.mat_index[key], size

    def new_id(self, idx: int, z: Zone) -> int:
        i = z.next_id
        z.next_id += 1
        self.ids[idx] = i
        self.final[idx] = i + z.offset
        self.by_final[i + z.offset] = idx
        return i

    # ---------- geometry ----------
    def polygons(self, ent: Entity) -> tuple[list[Polygon], list[float] | None]:
        polys: list[Polygon] = []
        origin_pts: list = []
        per = [brush_polygons(brush) for brush in ent.brushes]
        hidden: set = set()
        if ent.props.get("classname") in ("worldspawn", "func_interior"):
            # Faces buried in or pressed against another plain brush are neither drawn nor solid
            plain = [bool(ps) and all(p.face.texture.lower() not in SPECIAL for p in ps) for ps in per]
            hidden = hidden_faces(per, plain)
            self.hidden_faces += len(hidden)
        for bi, ps in enumerate(per):
            if ps and all(SPECIAL.get(p.face.texture.lower()) == "origin" for p in ps):
                origin_pts += [v for p in ps for v in p.verts]
                continue
            polys += [p for pi, p in enumerate(ps) if SPECIAL.get(p.face.texture.lower()) not in ("skip", "origin")
                      and ((bi, pi) not in hidden or p.face.texture.lower() in SPECIAL)]
        origin = None
        if origin_pts:
            origin = [(min(v[i] for v in origin_pts) + max(v[i] for v in origin_pts)) / 2 for i in range(3)]
        return polys, origin

    def mesh(self, name: str, polys: list[Polygon], pivot, ent: Entity) -> int | None:
        by_mat: dict[int, tuple[list, list, list, list, list]] = {}
        for p in polys:
            mi, size = self.material(p.face.texture, ent)
            if self.glb.gltf["materials"][mi]["name"].startswith("tex_"):
                self.faces += 1
                self.textured += self.data.texture_size(bsi_of(p.face.texture)) is not None
            pos, nrm, uv, own, idx = by_mat.setdefault(mi, ([], [], [], [], []))
            n = (p.normal[0], p.normal[2], -p.normal[1])
            base = len(pos)
            for v in p.verts:
                pos.append(tuple(gpos([v[0] - pivot[0], v[1] - pivot[1], v[2] - pivot[2]])))
                nrm.append(n)
                uv.append(face_uv(p.face, v, size))
                own.append((0.0, 0.0))
            for t in range(1, len(p.verts) - 1):
                idx.append((base, base + t, base + t + 1))
        if not by_mat:
            return None
        prims = []
        b = self.glb
        for mi, (pos, nrm, uv, own, idx) in sorted(by_mat.items()):
            prims.append({"attributes": {"POSITION": b.accessor(pos, "VEC3", 5126, 34962, True),
                                         "NORMAL": b.accessor(nrm, "VEC3", 5126, 34962),
                                         "TEXCOORD_0": b.accessor(uv, "VEC2", 5126, 34962),
                                         "TEXCOORD_1": b.accessor(own, "VEC2", 5126, 34962)},
                          "indices": b.accessor([i for tri in idx for i in tri], "SCALAR", 5125, 34963),
                          "material": mi})
        b.gltf["meshes"].append({"name": name, "primitives": prims})
        return len(b.gltf["meshes"]) - 1

    def box_polys(self, centre, half: float) -> list[Polygon]:
        c, h = centre, half
        lo, hi = [c[i] - h for i in range(3)], [c[i] + h for i in range(3)]
        tex = "special/clip"

        def face(p1, p2, p3):
            return Face((tuple(p1), tuple(p2), tuple(p3)), tex, (None, 0.0), (None, 0.0))
        faces = [face(lo, (lo[0], lo[1] + 1, lo[2]), (lo[0], lo[1], lo[2] + 1)),
                 face(lo, (lo[0], lo[1], lo[2] + 1), (lo[0] + 1, lo[1], lo[2])),
                 face(lo, (lo[0] + 1, lo[1], lo[2]), (lo[0], lo[1] + 1, lo[2])),
                 face(hi, (hi[0], hi[1] + 1, hi[2]), (hi[0] + 1, hi[1], hi[2])),
                 face(hi, (hi[0] + 1, hi[1], hi[2]), (hi[0], hi[1], hi[2] + 1)),
                 face(hi, (hi[0], hi[1], hi[2] + 1), (hi[0], hi[1] + 1, hi[2]))]
        return brush_polygons(faces)

    # ---------- entities ----------
    def origin_of(self, ent: Entity) -> list[float] | None:
        return _vec(ent.props.get("origin", ""))

    def links(self, ent: Entity) -> list[int]:
        """The ids `target` names, as stored in the entity's zone file: the game adds the zone's offset to every
        link of an interior's object (interiors.gd _shift_links), so a link into another zone still arrives."""
        out: list[int] = []
        idx = self.ents.index(ent)
        for name in ent.props.get("target", "").split():
            ids = self.names.get(name)
            if not ids:
                self.err(ent, f"target {name!r} names no entity (give one a matching targetname)")
                continue
            own = self.final.get(idx)
            if own in ids:
                self.err(ent, f"target {name!r} names the entity itself")
                continue
            for t in ids:
                ti = self.by_final[t]
                if (self.ents[ti].props.get("classname") == "info_teleport_destination"
                        and self.zone_of.get(ti) is not self.zone_of.get(idx)):
                    self.err(ent, f"target {name!r}: a teleport can't lead into or out of an interior (use a "
                                  "func_interior_door and an info_interior_destination)")
                elif self.ents[ti].props.get("classname") == "info_interior_destination":
                    self.err(ent, f"target {name!r} is an info_interior_destination: only a func_interior_door "
                                  "(or a prop_model's door_to) leads there")
            out += [t - self.zone.offset for t in ids]
        return out

    def named(self, ent: Entity, key: str, cls: str) -> int | None:
        """The one entity of class `cls` that key `key` names (its entity index), or None with an error."""
        name = ent.props.get(key, "").strip()
        ids = self.names.get(name, []) if name else []
        hits = [self.by_final[t] for t in ids if self.ents[self.by_final[t]].props.get("classname") == cls]
        if not name:
            self.err(ent, f"no {key}: name an {cls}")
        elif len(hits) != 1:
            self.err(ent, f"{key} {name!r} must name exactly one {cls} ({len(hits)} found)")
        else:
            return hits[0]
        return None

    def machine(self, ent: Entity, controllers: list[dict], links: list[int] | None = None) -> dict | None:
        props = ent.props
        if props.get("sound", "").strip():
            sound = _int(props, "sound", 0) or None   # "0": silent
            if sound is not None and self.data.has_sound(sound) is False:
                self.warn(ent, f"sound {sound}: the game has no such sound (STRU 121 is the original's sound record, "
                               f"not a sound id); the original doors and lifts use 42, switches 60")
        else:
            sound = DEFAULT_SOUNDS.get(props.get("classname", ""))
        mode = {"single": 0, "multi": 1}.get(props.get("only", "").lower())
        if props.get("only", "") and mode is None:
            self.err(ent, f"only {props['only']!r}: use single or multi")
        item_only = props.get("needs_item", "0") not in ("", "0")
        links = links or []
        if not (controllers or links or sound or mode is not None or item_only):
            return None
        return {"controllers": controllers, "links": links, "sound": sound, "mode": mode, "item_only": item_only}

    def mover(self, ent: Entity, polys: list[Polygon]) -> dict:
        props = ent.props
        move = _vec(props.get("move", ""))
        if move is None:
            zs = [v[2] for p in polys for v in p.verts] or [0.0]
            move = [0.0, 0.0, max(zs) - min(zs) - _int(props, "lip", 8)]
        ms = max(0, _int(props, "duration", 1000))
        flags = "" if props.get("once", "0") not in ("", "0") else "R"
        d = xn_delta(move)
        return {"type": MOVER, "params": d + [ms], "flags": flags,
                "delta_m": [round(move[0] * MPU, 4) + 0.0, round(move[2] * MPU, 4) + 0.0,
                            round(-move[1] * MPU, 4) + 0.0], "duration_ms": ms}

    def rotator(self, ent: Entity) -> dict:
        props = ent.props
        speed = float(props.get("speed", 90) or 90)
        axis = props.get("axis", "z").lower()
        s = 1 if speed >= 0 else -1
        ms = int(round(360.0 / max(abs(speed), 1e-3) * 1000))
        angles = {"x": [2048 * s, 0, 0], "z": [0, -2048 * s, 0], "y": [0, 0, 2048 * s]}.get(axis)   # z turns flip into the game
        if angles is None:
            self.err(ent, f"axis {axis!r}: use x, y or z")
            angles = [0, -2048 * s, 0]
        return {"type": ROTATOR, "params": angles + [ms], "flags": "C", "angles": angles, "duration_ms": ms}

    def brush_entity(self, idx: int, ent: Entity, polys: list[Polygon], pivot) -> None:
        cls = ent.props["classname"]
        oid = self.ids[idx]
        model = "WORLD" if cls in ("worldspawn", "func_interior") else "MK" + cls.split("_", 1)[-1].upper()[:6]
        node = f"obj{oid}_{model}"
        mesh = self.mesh(node, polys, pivot, ent)
        if mesh is None:
            if cls != "worldspawn":
                self.err(ent, "no faces (every brush is skip or origin, or a brush is inside out)")
            return
        self.glb.add_node({"name": node, "mesh": mesh, "translation": gpos(pivot),
                           "extras": {"id": oid, "model": model}}, self.geo)
        entry = {"id": oid, "model": model, "node": node, "kind": "static", "solid": True, "door": None,
                 "machine": None, "extra": []}
        if not _int(ent.props, "shadows", 1):
            entry["no_shadow"] = True   # modern lighting: never a shadow caster (Bloodpit's laser)
        ctrls: list[dict] = []
        links: list[int] = []
        named = bool(ent.props.get("targetname"))
        if cls == "func_door":
            mv = self.mover(ent, polys)
            # : auto opens it when bumped (the original's touch controller) as well as used (Select from the usual
            # reach still works, "no Use needed" is not "no Use"); close_after (ms) shuts an opened door by itself
            # after that wait, so it runs out and back
            auto = ent.props.get("auto", "0").strip() not in ("", "0")
            close = _int(ent.props, "close_after", 0)
            if close > 0:
                mv["close_ms"] = close
                if "R" not in mv["flags"]:
                    mv["flags"] += "R"
            openers = [{"type": USE, "params": [0] * 6, "flags": ""}]
            if auto:
                openers.append({"type": TOUCH, "params": [0] * 6, "flags": ""})
            ctrls = ([] if named else openers) + [mv]
        elif cls == "func_plat":
            mv = self.mover(ent, polys)
            ctrls = ([] if named else [{"type": STEP, "params": [0] * 6, "flags": ""}]) + [mv]
        elif cls == "func_button":
            ctrls = [{"type": USE, "params": [0] * 6, "flags": ""}]
            links = self.links(ent)
            if not links:
                self.warn(ent, "a button with no target does nothing")
        elif cls == "trigger_touch":
            ctrls = [{"type": TOUCH, "params": [0] * 6, "flags": ""}]
            links = self.links(ent)
        elif cls == "trigger_step":
            ctrls = [{"type": STEP, "params": [0] * 6, "flags": ""}]
            links = self.links(ent)
        elif cls == "func_rotating":
            ctrls = [self.rotator(ent)]
        elif cls == "func_interior_door":
            rec = self.interior_record(ent, "target", idx)
            if rec is not None:
                entry["interior"] = rec
        elif cls in ("func_plaque", "func_riddle"):
            ctrls, links = self.plaque_riddle(ent, entry, cls)
        elif cls == "func_heal":
            if "health" in ent.props:
                entry["heal"] = _int(ent.props, "health", 0)
            if "spell_points" in ent.props:
                entry["spell_heal"] = _int(ent.props, "spell_points", 0)
            if "heal" not in entry and "spell_heal" not in entry:
                self.warn(ent, "a healing spot with neither health nor spell_points")
        if cls in ("trigger_touch", "trigger_step") and not links:
            self.warn(ent, "a trigger with no target does nothing")
        entry["machine"] = self.machine(ent, ctrls, links)
        mv = next((c for c in ctrls if c["type"] == MOVER), None)
        if mv is not None:
            entry["kind"] = "door"
            by_use = any(c["type"] == USE for c in ctrls)
            entry["door"] = {"delta_m": mv["delta_m"], "duration_s": mv["duration_ms"] / 1000.0,
                             "sound": entry["machine"]["sound"], "by_use": by_use, "locked": False,
                             "linked": not by_use}
        elif cls in ("func_button", "func_riddle"):
            entry["kind"] = "switch"
        elif ctrls:
            entry["kind"] = "other"
        self.objects.append(entry)

    # ---------- interiors, texts (R11-28, R11-30) ----------
    def interior_record(self, ent: Entity, key: str, idx: int) -> dict | None:
        """A door's interior record (STRU 100, as bsre exports it): where it leads and, into an interior, that
        interior's view (light x 256 = ambient, haze 0 = HAZE.555 else 444, its water height)."""
        di = self.named(ent, key, "info_interior_destination")
        if di is None:
            return None
        dz = self.zone_of[di]
        if dz is self.main:
            return {"name": self.stem, "dest": self.dest[di], "light": 0, "haze": 0, "water": NO_WATER}
        self.first_door.setdefault(dz.name, self.final[idx])
        return {"name": dz.name, "dest": self.dest[di], "light": dz.light, "haze": dz.haze, "water": dz.water}

    def read_text(self, ent: Entity, required: bool = True) -> str | None:
        """An entity's own text: `text` (\\n breaks a line) or `text_file` (a .txt by the map). Never game text."""
        props = ent.props
        if props.get("text_file", "").strip():
            rel = props["text_file"].strip()
            path = (self.base_dir or Path(".")) / rel
            if not path.is_file():
                self.err(ent, f"text_file {rel}: no such file (the path starts at the map's folder)")
                return None
            raw = path.read_text(encoding="utf-8", errors="replace")
        elif props.get("text", "") != "":
            raw = props["text"].replace("\\n", "\n")
        else:
            if required:
                self.err(ent, "no text: give it a text (\\n breaks a line) or a text_file")
            return None
        raw = raw.replace("\r\n", "\n")
        bad = sorted({c for c in raw if not (" " <= c <= "~" or c in "\n\t")})
        if bad:
            self.warn(ent, f"the game's fonts have no letters for {''.join(bad)!r}")
        return raw

    def add_text(self, text: str) -> int:
        n = TEXT_BASE + len(self.texts) + 1
        self.texts[str(n)] = [text]
        return n

    def plaque_riddle(self, ent: Entity, entry: dict, cls: str) -> tuple[list[dict], list[int]]:
        """A plaque (STRU 114: its text on the message line when used) or a riddle (STRU 113: a question; the
        right answer fires the targets once). Returns the riddle's controllers and links."""
        p = ent.props
        if cls == "func_riddle" or p.get("question") or p.get("answers"):
            q, a = p.get("question", "").strip(), p.get("answers", "").strip()
            if not q:
                self.err(ent, "no question")
            if not a:
                self.err(ent, "no answers: the right answers, comma separated")
            if not p.get("target", "").strip():
                self.err(ent, "no target: a riddle opens what it targets when answered")
            links = self.links(ent)
            if q and a:
                entry["riddle"] = [self.add_text(q.replace("\\n", "\u00fd")), self.add_text(a)]   # 0xFD: a new line
            return [{"type": USE, "params": [0] * 6, "flags": ""}], links
        if cls == "func_plaque" or p.get("text", "") != "" or p.get("text_file", "").strip():
            t = self.read_text(ent)
            if t is not None:
                entry["plaque"] = self.add_text(re.sub(r"\s*\n\s*", " ", t).strip())   # plaques drop line ends
        return [], []

    def model_object(self, idx: int, ent: Entity, model: str, angs: list[int], extra: dict) -> dict:
        oid = self.ids[idx]
        origin = self.origin_of(ent) or [0.0, 0.0, 0.0]
        name = model.upper()
        if self.data.has_model(name) is False:
            self.warn(ent, f"model {name} is not in the converted models")
        entry = {"id": oid, "model": model.lower(), "node": f"obj{oid}_{name}", "kind": "static",
                 "solid": ent.props.get("solid", "1") not in ("0",), "door": None, "machine": None, "extra": [],
                 "model_ref": name, "pos": gpos(origin), "angs": angs}
        entry.update(extra)
        if not _int(ent.props, "shadows", 1):
            entry["no_shadow"] = True
        return entry

    def angs(self, ent: Entity, default: list[int]) -> list[int]:
        # TrenchBroom's own keys turn the model as its preview shows (model previews); `angs` stays as before
        if ent.props.get("angles", "").strip():
            v = _vec(ent.props["angles"])
            if v is not None:
                return editor_angs(tuple(float(x) for x in v), None, default)
            self.warn(ent, "angles: give pitch yaw roll in degrees")
        if "angle" in ent.props and not ent.props.get("angs", "").strip():
            return editor_angs(None, float(ent.props["angle"]), default)
        raw = _vec(ent.props.get("angs", ""))
        a = [int(v) for v in raw] if raw else list(default)
        if "angle" in ent.props:
            a[1] += int(round(float(ent.props["angle"]) * 2048 / 360))
        return a

    def item_code(self, ent: Entity, item: str, magic: str | None, random: str = "") -> dict | None:
        try:
            rk = RANDOM_ALIASES.get(random.strip().lower(), random.strip().lower())
            if rk == "weapon":
                return {"kind": "random_weapon", "type": 23, "magic": None}
            if rk == "magic":
                return {"kind": "random_magic", "type": None, "magic": int(magic) if magic else -1}
            if rk in RANDOM_KINDS:
                return {"kind": f"random_{rk}", "type": None, "magic": None}
            if rk:
                self.warn(ent, f"random {random!r}: one of {', '.join(RANDOM_ALL)}; read as a random magic item")
                return {"kind": "random_magic", "type": None, "magic": -1}
            if item.strip().lower() == "amulet" and magic is not None:
                return self.amulet(ent, magic)
            t = _lookup(item, self.data.items, "item", len(self.data.items) or None)
            if magic not in (None, ""):
                return {"kind": "magic", "type": t, "magic": int(magic)}
            return {"kind": "plain", "type": t, "magic": None}
        except ValueError as e:
            self.err(ent, str(e))
            return None

    def motion(self, ent: Entity) -> dict:
        """(see the code)"""
        out: dict = {}
        for key in ("spin", "bob"):
            raw = ent.props.get(key, "").strip()
            if not raw:
                continue
            try:
                v = float(raw)
            except ValueError:
                self.warn(ent, f"{key} {raw!r}: a number ({'degrees a second' if key == 'spin' else 'map units'})")
                continue
            if v != 0.0:
                out[key] = v if key == "spin" else abs(v) * MPU
        return out

    def letter(self, ent: Entity, value: str) -> int | None:
        v = value.strip().lower()
        if len(v) != 1 or not "a" <= v <= "z":
            self.err(ent, f"letter {value!r}: one letter a-z (the sigil and its amulet share it)")
            return None
        return ord(v) - ord("a")

    def amulet(self, ent: Entity, letter: str) -> dict | None:
        """A Sigil Amulet (ids 9001 + the letter's place: sigils.gd FIRST_ID), as the original's loot."""
        n = self.letter(ent, letter)
        return None if n is None else {"kind": "sigil", "type": None, "magic": SIGIL_AMULET + n}

    def contents(self, ent: Entity) -> list[dict]:
        out = []
        for part in ent.props.get("contents", "").split(";"):
            part = part.strip()
            if not part:
                continue
            item, _, magic = part.partition(":")
            if item.strip().lower() == "random":   # "random:<kind>" (RANDOM_ALL), as item_world's random
                rk = RANDOM_ALIASES.get(magic.strip().lower(), magic.strip().lower())
                if rk not in RANDOM_ALL:
                    self.warn(ent, f"contents {part!r}: random:<kind>, a kind of {', '.join(RANDOM_ALL)}")
                    continue
                code = self.item_code(ent, "", None, rk)
                if code is None:
                    continue
                out.append(code)
                continue
            code = self.item_code(ent, item, magic.strip() or None)
            if code:
                out.append(code)
        return out

    def light_colour(self, ent: Entity) -> list[float] | None:
        """A light's "_color" (or "color"): "R G B" as 0-1 floats (TrenchBroom's colour picker) or 0-255 numbers
        (any part above 1), or a hex "#rrggbb". None when unset; a bad value warns and is left out."""
        key = "_color" if ent.props.get("_color", "").strip() else "color"
        value = ent.props.get(key, "").strip()
        if not value:
            return None
        rgb = _parse_colour(value)
        if rgb is None:
            self.warn(ent, f"{key} {value!r}: a colour is \"R G B\" (0-1 or 0-255) or \"#rrggbb\"; left white")
        return rgb

    def facing(self, ent: Entity) -> dict:
        """A start's or teleport destination's heading from TrenchBroom's arrow: {"yaw": the Godot yaw in radians (0
        faces -Z = map +Y; the editor's yaw 0 is map +X)}, or {} without an `angle` / `angles` key: the game then
        keeps its own heading, as on the original levels, whose markers carry none."""
        deg = None
        if ent.props.get("angles", "").strip():
            v = _vec(ent.props["angles"])
            if v is not None:
                deg = float(v[1])   # pitch yaw roll: only the yaw turns the view
            else:
                self.warn(ent, "angles: give pitch yaw roll in degrees")
        elif ent.props.get("angle", "").strip():
            try:
                deg = float(ent.props["angle"])
            except ValueError:
                self.warn(ent, "angle: give the facing in degrees")
        if deg is None:
            return {}
        return {"yaw": round(math.remainder(math.radians(deg - 90.0), 2 * math.pi), 5) + 0.0}

    def point_entity(self, idx: int, ent: Entity) -> None:
        cls = ent.props["classname"]
        origin = self.origin_of(ent)
        if origin is None:
            self.err(ent, "no origin")
            return
        oid = self.ids.get(idx)
        flat_machine = self.machine(ent, [])
        if cls in START_FLATS:
            if self.zone is not self.main:
                self.err(ent, f"a start can't be inside a func_interior ({self.zone.name}): players start in the level")
            self.flats.append({"id": oid, "file": START_FLATS[cls], "pos": gpos(origin), "machine": flat_machine,
                               **self.facing(ent)})
        elif cls == "info_teleport_destination":
            m = flat_machine or {"controllers": [], "links": [], "sound": None, "mode": None, "item_only": False}
            self.flats.append({"id": oid, "file": "user", "pos": gpos(origin), "machine": m, **self.facing(ent)})
        elif cls == "info_interior_destination":
            # a destination table entry (STRU 101, interiors.gd finish): a marker flat that is never drawn
            self.flats.append({"id": oid, "file": "user", "pos": gpos(origin), "machine": flat_machine,
                               "destination": self.dest[idx]})
        elif cls == "trigger_delay":
            links = self.links(ent)
            if not links:
                self.warn(ent, "a delay with no target does nothing")
            m = self.machine(ent, [{"type": RELAY, "params": [0, max(0, _int(ent.props, "delay", 1000))],
                                     "flags": ""}], links)
            self.flats.append({"id": oid, "file": "trigger", "pos": gpos(origin), "machine": m})
        elif cls == "misc_flat":
            sprite = ent.props.get("sprite", "").strip().lower()
            if not sprite:
                self.err(ent, "no sprite name")
                return
            self.flats.append({"id": oid, "file": sprite, "pos": gpos(origin), "machine": flat_machine})
        elif cls == "light":
            rec = {"id": oid, "kind": 0, "pos": gpos(origin), "radius": max(1, _int(ent.props, "radius", 256)),
                   "brightness": max(0, _int(ent.props, "brightness", 40))}
            colour = self.light_colour(ent)
            if colour is not None:
                rec["colour"] = colour   # modern lighting only; the original's shading has no colour
            if _int(ent.props, "flicker", 0):
                rec["flicker"] = True    # the flame flicker (level_lighting.gd flicker_radius)
            if not _int(ent.props, "shadows", 1):
                rec["no_shadow"] = True  # modern lighting: never one of the shadow-casting lights
            self.lights.append(rec)
        elif cls == "monster_spawn":
            setting = None
            if ent.props.get("creature", "").strip():
                try:
                    t = _lookup(ent.props["creature"], self.data.creatures, "creature", 16)
                    setting = [t + 1, 0, 0, 0, max(0, _int(ent.props, "health", 0))]
                except ValueError as e:
                    self.err(ent, str(e))
            self.flats.append({"id": oid, "file": "monster1", "pos": gpos(origin), "machine": flat_machine})
            sp = {"id": self.final[idx], "pos": gpos(origin), "code": None, "setting": setting, "loot": [],
                  "creature": None, "start_state": 9, "overrides": {}}
            if self.zone is self.main:
                self.spawns.append(sp)
            else:
                sp["zone"] = self.zone.name   # an interior's creatures (build/monsters "interior_spawns")
                self.interior_spawns.append(sp)
        elif cls == "item_world":
            potion = None
            code = None
            if ent.props.get("potion", "").strip():
                # a potion of that kind (STRU 115, world_items.gd level_potion): the Potion template alone has none
                try:
                    potion = int(ent.props["potion"])
                except ValueError:
                    self.err(ent, f"potion {ent.props['potion']!r}: use the potion's kind number")
                    return
            elif ent.props.get("amulet", "").strip():
                code = self.amulet(ent, ent.props["amulet"])
                if code is None:
                    return
            else:
                code = self.item_code(ent, ent.props.get("item", ""), ent.props.get("magic"),
                                      ent.props.get("random", ""))
                if code is None:
                    return
                raw = ent.props.get("count", "").strip()
                if raw:   # an exact stack of arrows (2 or more lie as a quiver)
                    try:
                        n = int(raw)
                    except ValueError:
                        n = 0
                    if n < 1:
                        self.warn(ent, f"count {raw!r}: a whole number of 1 or more; left out")
                    elif code.get("type") != ARROWS or code.get("kind") != "plain":
                        self.warn(ent, "count is for Arrows (item 22); left out")
                    else:
                        code["count"] = n
                raw = ent.props.get("rand", "").strip()
                if raw:   # a set item comes back re-rolled (its material) in a PvP game
                    if raw != "1" and raw != "0":
                        self.warn(ent, f"rand {raw!r}: 1 (come back re-rolled) or 0; left out")
                    elif str(code.get("kind", "")).startswith("random_"):
                        self.warn(ent, "rand is for a set item: a random item always comes back re-rolled; left out")
                    elif raw == "1":
                        code["reroll"] = True
            node = f"obj{oid}_MKITEM"
            mesh = self.mesh(node, self.box_polys([0.0, 0.0, 0.0], ITEM_BOX), [0.0, 0.0, 0.0], ent)
            gnode = {"name": node, "mesh": mesh, "translation": gpos(origin), "extras": {"id": oid, "model": "MKITEM"}}
            yaw = self.facing(ent).get("yaw")
            if yaw is not None:   # TrenchBroom's arrow turns the item (its model's front is -Z)
                gnode["rotation"] = [0.0, round(math.sin(yaw / 2), 6), 0.0, round(math.cos(yaw / 2), 6)]
            self.glb.add_node(gnode, self.geo)
            self.objects.append({"id": oid, "model": "mkitem", "node": node, "kind": "item", "solid": True,
                                 "door": None, "machine": self.machine(ent, [{"type": USE, "params": [0] * 6,
                                                                              "flags": ""}]),
                                 "extra": [], **({"potion": potion} if potion is not None else {"world_item": code})})
        elif cls == "sigil":
            n = self.letter(ent, ent.props.get("letter", ""))
            if n is None:
                return
            name = "sigil" + chr(ord("a") + n)
            entry = self.model_object(idx, ent, name, self.angs(ent, [0, 0, 0]), {"sigil": n})
            self.objects.append(entry)
        elif cls == "item_book":
            text = self.read_text(ent)
            if text is None:
                return
            n = BOOK_BASE + len(self.books) + 1
            self.books[str(n)] = text.replace("\n", "\r\n")   # the book rules read CRLF (bs_text.book_lines)
            model = "scroll" if ent.props.get("scroll", "0") not in ("", "0") else "book"
            entry = self.model_object(idx, ent, model, self.angs(ent, [0, 0, 0]), {"book": n})
            entry["kind"] = "item"
            self.objects.append(entry)
        elif cls == "prop_model":
            model = ent.props.get("model", "").strip()
            if not model:
                self.err(ent, "no model name")
                return
            extra: dict = {}
            items = self.contents(ent)
            if items:
                extra["contents"] = items
            # the model's usual pose in the original levels unless turned (was 512 0 0 for every model)
            entry = self.model_object(idx, ent, model, self.angs(ent, natural_pose(self.data.build, model)), extra)
            ctrls, links = self.plaque_riddle(ent, entry, cls)
            if "riddle" not in entry and not ctrls:
                links = self.links(ent) if ent.props.get("target") else []
                ctrls = [{"type": USE, "params": [0] * 6, "flags": ""}] if items or links else []
            if ent.props.get("door_to", "").strip():
                rec = self.interior_record(ent, "door_to", idx)
                if rec is not None:
                    entry["interior"] = rec
            entry["machine"] = self.machine(ent, ctrls, links)
            if ctrls:
                entry["kind"] = "switch" if links else "item"
            entry.update(self.motion(ent))
            self.objects.append(entry)
        elif cls in CTF_MODELS:
            model = CTF_MODELS[cls]
            entry = self.model_object(idx, ent, model, self.angs(ent, CTF_ANGS[model]), {})
            if model.endswith("base"):
                entry["kind"] = "item"
                entry["machine"] = {"controllers": [{"type": USE, "params": [0] * 6, "flags": ""}], "links": [],
                                    "sound": BASE_SOUND, "mode": None, "item_only": False}
            self.objects.append(entry)

    # ---------- the whole map ----------
    def entity_polys(self, i: int) -> tuple[list[Polygon], list[float] | None]:
        if i not in self.polys:
            self.polys[i] = self.polygons(self.ents[i])
        return self.polys[i]

    def where(self, i: int) -> list[float] | None:
        """The point that decides an entity's zone: a point entity's origin, a brush entity's bounds centre."""
        e = self.ents[i]
        if not e.brushes:
            return self.origin_of(e)
        vs = [v for p in self.entity_polys(i)[0] for v in p.verts]
        vs += [v for b in e.brushes for f in b for v in f.points] if not vs else []
        if not vs:
            return None
        return [(min(v[k] for v in vs) + max(v[k] for v in vs)) / 2 for k in range(3)]

    def make_zones(self, valid: list[int]) -> None:
        """R11-28: each func_interior is an interior; every entity whose place lies inside its bounds belongs to it."""
        seen: dict[str, int] = {}
        for i in valid:
            e = self.ents[i]
            if e.props["classname"] != "func_interior":
                continue
            raw = e.props.get("name", "").strip().upper()
            if not ZONE_NAME.fullmatch(raw):
                self.err(e, f"name {e.props.get('name', '')!r}: 1-8 letters, digits or _ (it names the interior's files)")
                raw = f"INT{len(self.zones)}"
            if raw == self.stem:
                self.err(e, f"name {raw}: an interior can't take the map's own name")
            if raw in seen:
                self.err(e, f"name {raw}: two func_interior with one name")
            seen[raw] = i
            z = self.new_zone(raw, ID_STEP * len(self.zones), e)
            vs = [v for p in self.entity_polys(i)[0] for v in p.verts]
            z.bounds = ([min(v[k] for v in vs) for k in range(3)], [max(v[k] for v in vs) for k in range(3)]) if vs else None
            amb = min(max(0, _int(e.props, "ambient", AMBIENT_CAP)), AMBIENT_CAP)
            z.light = min(63, amb // 256)
            fog = e.props.get("fog", "black").strip().lower() or "black"
            if fog not in INSIDE_HAZE:
                self.err(e, f"fog {fog!r}: an interior's fog is black or grey (the original's two)")
            z.haze = INSIDE_HAZE.get(fog, 0)
            self.zones.append(z)
            self.zone_of[i] = z
        for i in valid:
            if i in self.zone_of:
                continue
            at = self.where(i)
            inside = [z for z in self.zones[1:] if z.bounds and at is not None
                      and all(z.bounds[0][k] - 1e-3 <= at[k] <= z.bounds[1][k] + 1e-3 for k in range(3))]
            if len(inside) > 1:
                self.err(self.ents[i], "inside two func_interior: " + ", ".join(z.name for z in inside))
            self.zone_of[i] = inside[0] if inside else self.main

    def waters(self, valid: list[int], world: Entity) -> None:
        """R11-26: each zone's one water height (units, y down: map z -> -z), from func_water tops or a key."""
        tops: dict[str, list[tuple[int, Entity]]] = {}
        for i in valid:
            e = self.ents[i]
            if e.props["classname"] == "func_water":
                zs = [v[2] for b in e.brushes for p in brush_polygons(b) for v in p.verts]
                if zs:
                    tops.setdefault(self.zone_of[i].name, []).append((int(round(max(zs))), e))
        for z in self.zones:
            key_ent = world if z is self.main else z.ent
            raw = key_ent.props.get("water", "").strip()
            levels = [(t, e) for t, e in tops.get(z.name, [])]
            if raw:
                try:
                    levels.append((int(round(float(raw))), key_ent))
                except ValueError:
                    self.err(key_ent, f"water {raw!r}: the surface's height (map z)")
            heights = sorted({t for t, _ in levels})
            if len(heights) > 1:
                where = "the level" if z is self.main else z.name
                self.err(levels[-1][1], f"one water height per zone ({where} has {heights}): the port's water, "
                                        "like the original's, is one surface")
            if heights:
                w = -heights[0]
                if w == NO_WATER:
                    self.err(levels[0][1], f"water at z {heights[0]} is the game's 'no water' value; move it")
                z.water = w

    def run(self) -> Result:
        res = self.res
        if not self.ents or self.ents[0].props.get("classname") != "worldspawn":
            res.errors.append("the map has no worldspawn first (is it a TrenchBroom .map?)")
            return res
        world = self.ents[0]
        for e in self.ents[1:]:
            if e.props.get("classname") in GROUPS:
                world.brushes += e.brushes
        valid: list[int] = []
        for i, e in enumerate(self.ents):
            cls = e.props.get("classname", "")
            if cls in GROUPS:
                continue
            if cls not in BRUSH_CLASSES and cls not in POINT_CLASSES:
                self.warn(e, f"unknown class {cls!r}, left out")
                continue
            if cls in BRUSH_CLASSES and not e.brushes:
                self.err(e, "a brush entity with no brushes")
                continue
            if cls in POINT_CLASSES and e.brushes:
                self.err(e, "a point entity with brushes")
                continue
            valid.append(i)
        self.zone_of[0] = self.main
        self.make_zones(valid)
        self.waters(valid, world)
        # ids per zone in map order (objects and flats share them; an interior's own geometry first); targetnames
        idd = [i for i in valid if self.ents[i].props["classname"] == "func_interior"]
        idd += [i for i in valid if i not in idd]
        for i in idd:
            cls = self.ents[i].props["classname"]
            if cls in ("func_water", "path_node"):
                continue
            self.new_id(i, self.zone_of[i])
            for name in self.ents[i].props.get("targetname", "").split():
                self.names.setdefault(name, []).append(self.final[i])
        n = 0
        for i in valid:
            if self.ents[i].props["classname"] == "info_interior_destination":
                n += 1
                while n in DEST_SKIP:
                    n += 1
                self.dest[i] = n
        for i, e in enumerate(self.ents):
            if i not in self.ids:
                continue
            self.use_zone(self.zone_of[i])
            if e.props["classname"] in BRUSH_CLASSES:
                polys, origin_brush = self.entity_polys(i)
                if e.props["classname"] in ("worldspawn", "func_interior"):
                    pivot = [0.0, 0.0, 0.0]
                else:
                    pivot = self.origin_of(e) or origin_brush
                    if pivot is None:
                        vs = [v for p in polys for v in p.verts] or [(0.0, 0.0, 0.0)]
                        pivot = [(min(v[k] for v in vs) + max(v[k] for v in vs)) / 2 for k in range(3)]
                self.brush_entity(i, e, polys, pivot)
            else:
                self.point_entity(i, e)
        self.use_zone(self.main)
        self.path_nodes(valid, world)
        for z in self.zones[1:]:
            if z.name not in self.first_door:
                self.warn(z.ent, f"no func_interior_door leads into {z.name}")
            if not any(o.get("interior") for o in z.objects):
                self.warn(z.ent, f"no way out of {z.name}: give it a func_interior_door to an "
                                 "info_interior_destination outside")
        res.meta = self.meta(world)
        mode = res.meta["mode"]
        primary = {"N": "single", "D": "deathmatch", "C": "team"}[mode]
        errs, warns = check_map(res.meta, primary)
        res.errors += errs
        res.warnings += warns
        uses = uses_for(mode, res.meta)
        for use in uses:
            if use != primary:
                e2, w2 = check_map(res.meta, use)
                res.warnings += [f"{use}: {m}" for m in e2]
                if mode == "D":   # team on a deathmatch map (its red starts): its own notes too (fewer than 8 red)
                    res.warnings += [f"{use}: {m}" for m in w2 if m not in warns]
        res.meta["checks"] = {"errors": list(res.errors), "warnings": list(res.warnings)}
        res.manifest = {"format": "bs-map", "version": 1, "file": self.stem, "title": res.meta["title"],
                        "mode": mode, "code": res.meta["code"], "play": res.meta["play"], "modkit": 1,
                        "map": self.source, "uses": uses}
        if res.meta.get("listed") is False:
            res.manifest["listed"] = False
        return res

    # ---------- path nodes (R11-31) ----------
    def blockers(self, z: Zone, world: Entity) -> list[list[Face]]:
        """The brushes that block a node's sight line in zone `z`: the static ones (the world or the interior's
        own, func_wall), not the doors."""
        out: list[list[Face]] = []
        for i, zz in self.zone_of.items():
            cls = self.ents[i].props.get("classname")
            if zz is z and cls in ("worldspawn", "func_interior", "func_wall"):
                out += self.ents[i].brushes
        return out

    def path_nodes(self, valid: list[int], world: Entity) -> None:
        idx = [i for i in valid if self.ents[i].props["classname"] == "path_node"]
        if not idx:
            return
        rng = max(0, _int(world.props, "node_range", NODE_RANGE))
        order = {i: k for k, i in enumerate(idx)}
        pos = {i: self.origin_of(self.ents[i]) for i in idx}
        names: dict[str, list[int]] = {}
        for i in idx:
            if pos[i] is None:
                self.err(self.ents[i], "no origin")
            for nm in self.ents[i].props.get("targetname", "").split():
                names.setdefault(nm, []).append(i)
        links: dict[int, set[int]] = {i: set() for i in idx}

        def join(a: int, b: int) -> None:
            if a != b:
                links[a].add(b)
                links[b].add(a)
        for i in idx:
            for nm in self.ents[i].props.get("target", "").split():
                if nm not in names:   # a node deleted in the editor leaves its name in the others' targets
                    self.warn(self.ents[i], f"target {nm!r} names no path_node (deleted?): that link is skipped")
                for j in names.get(nm, []):
                    join(i, j)
        blocks: dict[str, list] = {}
        if rng > 0:
            for a in idx:
                for b in idx:
                    if order[b] <= order[a] or pos[a] is None or pos[b] is None:
                        continue
                    za, zb = self.zone_of[a], self.zone_of[b]
                    if za is not zb or math.dist(pos[a], pos[b]) > rng:
                        continue
                    if za.name not in blocks:
                        blocks[za.name] = self.blockers(za, world)
                    pa = (pos[a][0], pos[a][1], pos[a][2] + NODE_EYE)
                    pb = (pos[b][0], pos[b][1], pos[b][2] + NODE_EYE)
                    if not any(segment_hits_brush(br, pa, pb) for br in blocks[za.name]):
                        join(a, b)
        for i in idx:
            if not links[i]:
                self.warn(self.ents[i], "a path_node with no links (nothing in sight within node_range, no target)")
            p = pos[i] or [0.0, 0.0, 0.0]
            self.nodes.append({"pos": gpos(p), "area": 0,
                               "links": [[order[j], int(round(math.dist(p, pos[j])))]
                                         for j in sorted(links[i], key=order.get) if pos[j] is not None]})

    def meta(self, world: Entity) -> dict:
        p = world.props
        mode = p.get("mode", "N").strip().upper()[:1] or "N"
        if mode not in MODES:
            self.err(world, f"mode {p['mode']!r}: use N (campaign style), D (deathmatch) or C (capture the flag)")
            mode = "N"
        far = max(64, _int(p, "far", 4096))
        table = []
        if p.get("creatures", "").strip():
            for c in p["creatures"].split():
                try:
                    table.append(_lookup(c, self.data.creatures, "creature", 16))
                except ValueError as e:
                    self.err(world, str(e))
            if len(table) != 4:
                self.err(world, "creatures: name four creature types (the level's spawn table)")
        extra: dict = {}
        if _int(p, "listed", 1) == 0:   # a map for building and testing (the Feature Room): kept out of the host lists
            extra["listed"] = False
        wc = self.water_color(world)
        if wc:
            extra["water_color"] = wc
        return extra | {
            "name": self.stem, "modkit": 1, "title": p.get("title", "").strip() or self.stem.title(),
            "mode": mode, "code": (p.get("code", "").strip() or self.stem[:4]).replace(" ", "")[:4],
            "play": max(1, _int(p, "play", 1 if mode == "N" else 4)),
            "metres_per_unit": MPU, "missing_models": [], "materials": self.materials, "views": [],
            "lights": self.lights, "flats": self.flats, "objects": self.objects,
            "texture_coverage": {"faces": self.faces, "textured": self.textured},
            "unresolved_textures": [], "inferred_textures": [],
            "interiors": [{"name": z.name, "door": [self.stem, self.first_door.get(z.name)]} for z in self.zones[1:]],
            "lighting": {"ambient": min(max(0, _int(p, "ambient", AMBIENT_CAP)), AMBIENT_CAP), "far": far,
                         "fog_start": _int(p, "fog_start", far - 512), "haze": self.haze(world)},
            "sky": self.sky(world),
            "water": self.main.water,
            "texts": self.texts, "books": self.books,
            "monsters": {"table": table, "chance": max(0, min(100, _int(p, "chance", 100))), "spawns": self.spawns,
                         "talk_defaults": {}, "play_number": None, "activation": 1500,
                         "interior_spawns": self.interior_spawns, "nodes": self.nodes},
        }

    def zone_meta(self, z: Zone) -> dict:
        """An interior's own json (interiors.gd add_zone reads objects, flats, lights, materials)."""
        return {"name": z.name, "modkit": 1, "metres_per_unit": MPU, "missing_models": [],
                "materials": z.materials, "views": [], "lights": z.lights, "flats": z.flats, "objects": z.objects,
                "interiors": [], "sky": None}

    def haze(self, world: Entity) -> str:
        """R11-27: `fog` by colour (grey / black / blue: the HAZE tables 444 / 555 / 666), else `haze` by id."""
        p = world.props
        fog = p.get("fog", "").strip().lower()
        if fog:
            if fog not in FOGS:
                self.err(world, f"fog {fog!r}: grey, black or blue (or a haze table id in haze)")
                return "555"
            return FOGS[fog]
        h = p.get("haze", "555").strip() or "555"
        if h not in FOGS.values():
            self.warn(world, f"haze {h}: the game has the tables 444 (grey), 555 (black) and 666 (blue)")
        return h

    def water_color(self, world: Entity) -> str | None:
        """worldspawn water_color: the map's water drawn in this colour ("#rrggbb" or "r g b"), e.g. a blood pit."""
        raw = world.props.get("water_color", "").strip()
        if not raw:
            return None
        m = re.fullmatch(r"#?([0-9a-fA-F]{6})", raw)
        if m:
            return "#" + m.group(1).lower()
        parts = raw.split()
        if len(parts) == 3 and all(re.fullmatch(r"\d{1,3}", x) and int(x) <= 255 for x in parts):
            return "#" + "".join(f"{int(x):02x}" for x in parts)
        self.warn(world, f"water_color {raw!r}: give #rrggbb or three numbers 0-255")
        return None

    def sky(self, world: Entity) -> dict | None:
        """R11-27: an original sky image by name (LEVELS.TXT's sky plane), or none."""
        p = world.props
        name = p.get("sky", "").strip().upper()
        if name in ("", "NONE"):
            return None
        if self.data.skies is not None and name not in self.data.skies:
            self.warn(world, f"sky {name} is not in the converted skies ({', '.join(sorted(self.data.skies))})")
        return {"image": name, "height": max(1, _int(p, "sky_height", SKY_HEIGHT))}


def uses_for(mode: str, meta: dict | None = None) -> list[str]:
    """The ways a map of this mode can be played (MULT06's filter, 0x640CD, plus single-play testing). Not original: a
    D map with info_player_red starts is a Team vs Team map too (the game's map_catalogue.gd reads the manifest's
    "uses")."""
    uses = {"N": ["single", "coop", "team"], "D": ["single", "deathmatch"], "C": ["single", "team"]}[mode]
    if mode == "D" and meta and any(str(f.get("file") or "").lower() == "rstart" for f in meta.get("flats", [])):
        uses = uses + ["team"]
    return uses


def check_map(meta: dict, use: str) -> tuple[list[str], list[str]]:
    """The game's mod_maps.gd has the same rules."""
    errs: list[str] = []
    warns: list[str] = []
    count: dict[str, int] = {}
    for f in meta.get("flats", []):
        k = str(f.get("file") or "").lower()
        count[k] = count.get(k, 0) + 1
    models: dict[str, int] = {}
    for o in meta.get("objects", []):
        m = str(o.get("model", "")).lower()
        models[m] = models.get(m, 0) + 1
    if not meta.get("objects"):
        errs.append("the map has no geometry")
    mode = str(meta.get("mode", "N"))
    if use == "single":
        if not count.get("start") and not count.get("bstart"):
            errs.append("no player start: add an info_player_start (or an info_player_blue)")
        return errs, warns
    if not count.get("bstart"):
        errs.append("no blue start: add info_player_blue markers")
    if use == "team" and not count.get("rstart"):
        errs.append("no red start: add info_player_red markers")
    if use == "deathmatch" or (use == "team" and mode in ("N", "D")):   # team respawns use the restart list there
        if not count.get("restart") and not count.get("monster1"):
            errs.append("no respawn point: add info_player_respawn markers")
    if use == "team" and mode == "C":
        for m, cls in (("rflag", "ctf_flag_red"), ("bflag", "ctf_flag_blue"), ("rbase", "ctf_base_red"),
                       ("bbase", "ctf_base_blue")):
            if models.get(m, 0) != 1:
                errs.append(f"a flag map needs exactly one {cls} ({models.get(m, 0)} found)")
    for k, cls in (("bstart", "info_player_blue"), ("rstart", "info_player_red")):
        if (k == "bstart" or use == "team") and 0 < count.get(k, 0) < 8:
            warns.append(f"only {count[k]} {cls} markers: up to 8 players need 8")
    return errs, warns


def safe_stem(name: str) -> str:
    s = re.sub(r"[^A-Za-z0-9_]", "_", name).upper().strip("_")
    return (s or "MAP")[:16]


def compile_map(map_path: Path, out_dir: Path, build: Path | None = None, force: bool = False) -> Result:
    map_path = Path(map_path)
    stem = safe_stem(map_path.stem)
    try:
        ents = parse_map(map_path.read_text(encoding="utf-8", errors="replace"))
    except ValueError as e:
        return Result(errors=[f"{map_path.name}: {e}"])
    c = Compiler(ents, Data(build), stem, map_path.name, map_path.parent)
    res = c.run()
    if res.errors and not force:
        return res
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    for z, entry in zip(c.zones[1:], res.meta["interiors"]):
        # an interior's files (R11-28); their hash goes into the map's json, so the map hash covers them
        z.glb.write(out_dir / f"{z.name}.glb")
        (out_dir / f"{z.name}.json").write_text(json.dumps(c.zone_meta(z), indent=1))
        entry["hash"] = hashlib.sha256((out_dir / f"{z.name}.glb").read_bytes()
                                       + (out_dir / f"{z.name}.json").read_bytes()).hexdigest()
    c.main.glb.write(out_dir / f"{stem}.glb")
    (out_dir / f"{stem}.json").write_text(json.dumps(res.meta, indent=1))
    (out_dir / "manifest.json").write_text(json.dumps(res.manifest, indent=1))
    res.out_dir = out_dir
    return res

