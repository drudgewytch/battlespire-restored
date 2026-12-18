"""Export Battlespire levels to glTF binary (.glb) for Godot, reading straight from the install.

Usage:
  python -m bsre.export_level "C:/GOG Games/Battlespire" out_dir            # every level
  python -m bsre.export_level "C:/GOG Games/Battlespire" out_dir L1 DMKK    # just these

Per level it writes out_dir/<NAME>.glb and out_dir/<NAME>.json (views, lights, flats,
per-object ids and raw script records, for the engine to use later), plus out_dir/index.json
listing every exported level with its in-game name from GAMEDATA/LEVELS.TXT.
With --models DIR it also writes every .3D model as DIR/<NAME>.glb (for the model browser).

glTF layout: one mesh per distinct model (shared between its placements), one node per
placed object (rotation + translation only, no scale), one primitive per 32-bit texture code,
material "tex_<code>". Textures are written once to out_dir/textures/<BSI>_<frame>.png and
referenced by relative URI (sampler REPEAT; masked BSIs use alphaMode MASK). Flat-colour codes
get their colour; codes that don't resolve keep a placeholder colour and are listed in the JSON
("unresolved_textures"); "texture_coverage" counts textured faces. Coordinates are Godot's
(Y up, -Z forward), in metres (level.METRES_PER_UNIT).
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import struct
import sys
from pathlib import Path

from .b3d import parse_3d
from .bsa import BsaArchive
from .level import (METRES_PER_UNIT, MODEL_FIXED, Level, godot_rotation, load_level,
                    to_godot_point)
from .objects import classify, machine, machine_from_extra
from .textures import TextureCache, flat_colour, plane_code, resolve

UV_UNIT = 16.0  # stored u/v are texels x 16 (the game multiplies by 1/16)
REPEAT = 10497


def _colour(tex: int) -> list[float]:
    h = hashlib.md5(str(tex).encode()).digest()
    return [0.25 + 0.6 * h[0] / 255, 0.25 + 0.6 * h[1] / 255, 0.25 + 0.6 * h[2] / 255, 1.0]


def _quat(m) -> list[float]:
    """3x3 rotation -> glTF quaternion [x, y, z, w]."""
    tr = m[0][0] + m[1][1] + m[2][2]
    if tr > 0:
        s = math.sqrt(tr + 1.0) * 2
        w, x, y, z = 0.25 * s, (m[2][1] - m[1][2]) / s, (m[0][2] - m[2][0]) / s, (m[1][0] - m[0][1]) / s
    elif m[0][0] > m[1][1] and m[0][0] > m[2][2]:
        s = math.sqrt(1.0 + m[0][0] - m[1][1] - m[2][2]) * 2
        w, x, y, z = (m[2][1] - m[1][2]) / s, 0.25 * s, (m[0][1] + m[1][0]) / s, (m[0][2] + m[2][0]) / s
    elif m[1][1] > m[2][2]:
        s = math.sqrt(1.0 + m[1][1] - m[0][0] - m[2][2]) * 2
        w, x, y, z = (m[0][2] - m[2][0]) / s, (m[0][1] + m[1][0]) / s, 0.25 * s, (m[1][2] + m[2][1]) / s
    else:
        s = math.sqrt(1.0 + m[2][2] - m[0][0] - m[1][1]) * 2
        w, x, y, z = (m[1][0] - m[0][1]) / s, (m[0][2] + m[2][0]) / s, (m[1][2] + m[2][1]) / s, 0.25 * s
    return [x, y, z, w]


PLACEHOLDER_UV = 128   # texels a UV of 1 spans on an untextured (placeholder) face, e.g. build/models


class GlbBuilder:
    def __init__(self, textures: TextureCache | None = None) -> None:
        self.textures = textures
        self.size: dict[int, tuple[int, int] | None] = {}   # code -> texture size (if textured)
        self.unresolved: set[int] = set()
        self.mesh_codes: dict[int, list[int]] = {}         # mesh -> face codes (for coverage)
        self.bin = bytearray()
        self.gltf: dict = {"asset": {"version": "2.0", "generator": "bsre.export_level"},
                           "scenes": [{"nodes": []}], "scene": 0, "nodes": [], "meshes": [],
                           "materials": [], "accessors": [], "bufferViews": [], "buffers": []}
        self.materials: dict[int, int] = {}
        self.material_bsi: dict[str, dict] = {}   # glTF material name -> its texture (for the shading data)

    def _view(self, data: bytes, target: int | None) -> int:
        while len(self.bin) % 4:
            self.bin.append(0)
        bv = {"buffer": 0, "byteOffset": len(self.bin), "byteLength": len(data)}
        if target:
            bv["target"] = target
        self.bin += data
        self.gltf["bufferViews"].append(bv)
        return len(self.gltf["bufferViews"]) - 1

    def accessor(self, values: list, kind: str, ctype: int, target: int, minmax: bool = False) -> int:
        width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3}[kind]
        fmt = {5126: "f", 5125: "I"}[ctype]
        flat = [c for v in values for c in (v if width > 1 else (v,))]
        acc = {"bufferView": self._view(struct.pack(f"<{len(flat)}{fmt}", *flat), target),
               "componentType": ctype, "count": len(values), "type": kind}
        if minmax:
            acc["min"] = [min(v[i] for v in values) for i in range(width)]
            acc["max"] = [max(v[i] for v in values) for i in range(width)]
        self.gltf["accessors"].append(acc)
        return len(self.gltf["accessors"]) - 1

    def material(self, tex: int) -> int:
        """Material for a 32-bit face code: the real texture when it resolves, the flat colour for
        flat-colour codes, otherwise a placeholder colour (and the code is reported)."""
        if tex in self.materials:
            return self.materials[tex]
        pbr = {"metallicFactor": 0.0, "roughnessFactor": 1.0}
        mat = {"name": f"tex_{tex}", "pbrMetallicRoughness": pbr, "extras": {"texture_id": tex}}
        self.size[tex] = None
        flat = flat_colour(tex)
        png = None
        if self.textures is not None and flat is None:
            ref = resolve(tex, self.textures.names)
            png = self.textures.png_for(ref) if ref else None
            if png is None:
                self.unresolved.add(tex)
            else:
                mat["extras"]["bsi"] = ref.bsi
                self.material_bsi[mat["name"]] = {"bsi": ref.bsi, "frame": ref.frame}
        if png is not None:
            uri, w, h, masked = png
            g = self.gltf
            if "samplers" not in g:
                g["samplers"] = [{"magFilter": 9728, "minFilter": 9986, "wrapS": REPEAT, "wrapT": REPEAT}]
                g["images"], g["textures"], self._images = [], [], {}
            if uri not in self._images:
                g["images"].append({"uri": uri})
                g["textures"].append({"sampler": 0, "source": len(g["images"]) - 1})
                self._images[uri] = len(g["textures"]) - 1
            pbr["baseColorTexture"] = {"index": self._images[uri]}
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            if masked:
                mat["alphaMode"] = "MASK"
                mat["alphaCutoff"] = 0.5
            self.size[tex] = (w, h)
        elif flat is not None:
            pbr["baseColorFactor"] = [flat[0] / 255, flat[1] / 255, flat[2] / 255, 1.0]
        else:
            pbr["baseColorFactor"] = _colour(tex)
        self.gltf["materials"].append(mat)
        self.materials[tex] = len(self.gltf["materials"]) - 1
        return self.materials[tex]

    def add_model(self, name: str, raw: bytes) -> int | None:
        model = parse_3d(raw)
        k = METRES_PER_UNIT / MODEL_FIXED
        by_tex: dict[int, tuple[list, list, list, list, list]] = {}
        codes: list[int] = []
        for pl in model.planes:
            if len(pl.point_ids) < 3:
                continue
            code = plane_code(pl)
            codes.append(code)
            self.material(code)
            tw, th = self.size.get(code) or (PLACEHOLDER_UV, PLACEHOLDER_UV)  # placeholder materials keep the old scale
            pos, nrm, uv, idx, own = by_tex.setdefault(code, ([], [], [], [], []))
            n = pl.normal or (0, 0, 0)
            ln = math.sqrt(n[0] ** 2 + n[1] ** 2 + n[2] ** 2) or 1.0
            gn = (n[0] / ln, -n[1] / ln, -n[2] / ln)
            base = len(pos)
            for pid, (u, v) in zip(pl.point_ids, pl.planar_texcoords(model.points)):
                x, y, z = model.points[pid]
                pos.append((x * k, -y * k, -z * k))
                nrm.append(gn)
                uv.append((u / UV_UNIT / tw, v / UV_UNIT / th))
                own.append((float(pl.self_light), 0.0))   # the face's own light (raw 0-63), for the shaders
            for t in range(1, len(pl.point_ids) - 1):  # fan; corner order matches the normal
                idx.append((base, base + t, base + t + 1))
        if not by_tex:
            return None
        prims = []
        for tex, (pos, nrm, uv, idx, own) in sorted(by_tex.items()):
            prims.append({
                "attributes": {"POSITION": self.accessor(pos, "VEC3", 5126, 34962, True),
                               "NORMAL": self.accessor(nrm, "VEC3", 5126, 34962),
                               "TEXCOORD_0": self.accessor(uv, "VEC2", 5126, 34962),
                               "TEXCOORD_1": self.accessor(own, "VEC2", 5126, 34962)},
                "indices": self.accessor([i for tri in idx for i in tri], "SCALAR", 5125, 34963),
                "material": self.material(tex)})
        self.gltf["meshes"].append({"name": name, "primitives": prims})
        self.mesh_codes[len(self.gltf["meshes"]) - 1] = codes
        return len(self.gltf["meshes"]) - 1

    def add_node(self, node: dict, parent: int | None = None) -> int:
        self.gltf["nodes"].append(node)
        i = len(self.gltf["nodes"]) - 1
        if parent is None:
            self.gltf["scenes"][0]["nodes"].append(i)
        else:
            self.gltf["nodes"][parent].setdefault("children", []).append(i)
        return i

    def write(self, path: Path) -> None:
        while len(self.bin) % 4:
            self.bin.append(0)
        self.gltf["buffers"] = [{"byteLength": len(self.bin)}]
        js = json.dumps(self.gltf, separators=(",", ":")).encode()
        js += b" " * (-len(js) % 4)
        total = 12 + 8 + len(js) + 8 + len(self.bin)
        with open(path, "wb") as f:
            f.write(struct.pack("<4sII", b"glTF", 2, total))
            f.write(struct.pack("<I4s", len(js), b"JSON") + js)
            f.write(struct.pack("<I4s", len(self.bin), b"BIN\x00") + bytes(self.bin))


def export(level: Level, models: BsaArchive, name: str, out: Path,
           textures: TextureCache | None = None) -> dict:
    """Write <out>/<name>.glb and .json. With `textures`, faces get real textures (PNGs written by
    the cache, referenced by relative URI); without, every texture code gets a placeholder colour."""
    b = GlbBuilder(textures)
    faces = textured = 0
    root = b.add_node({"name": name})
    geo = b.add_node({"name": "geometry"}, root)
    mesh_ids: dict[str, int | None] = {}
    missing = set()
    for o in level.objects:
        key = o.model.upper()
        if key not in mesh_ids:
            try:
                mesh_ids[key] = b.add_model(key, models.read(key + ".3D"))
            except KeyError:
                mesh_ids[key] = None
                missing.add(key)
        if mesh_ids[key] is None:
            continue
        for code in b.mesh_codes[mesh_ids[key]]:
            if flat_colour(code) is None:
                faces += 1
                textured += b.size.get(code) is not None
        b.add_node({"name": f"obj{o.id}_{key}", "mesh": mesh_ids[key],
                    "rotation": _quat(godot_rotation(o.angles)),
                    "translation": list(to_godot_point(o.pos)),
                    "extras": {"id": o.id, "model": key, "angs": list(o.angles), "sele": o.sele}}, geo)
    markers = b.add_node({"name": "views"}, root)
    for v in level.views:
        b.add_node({"name": f"view{v.id}", "translation": list(to_godot_point(v.pos)),
                    "rotation": _quat(godot_rotation(v.angles)),
                    "extras": {"angs": list(v.angles), "ambient": v.ambient, "kind": v.kind}}, markers)
    if level.lights:
        b.gltf.setdefault("extensionsUsed", []).append("KHR_lights_punctual")
        defs = []
        lroot = b.add_node({"name": "lights"}, root)
        for li in level.lights:
            defs.append({"type": "point", "color": [1.0, 0.92, 0.8],
                         "intensity": max(li.brightness, 1) * 0.5,      # GUESS
                         "range": max(li.radius, 1) * METRES_PER_UNIT})
            b.add_node({"name": f"light{li.id}", "translation": list(to_godot_point(li.pos)),
                        "extensions": {"KHR_lights_punctual": {"light": len(defs) - 1}},
                        "extras": {"radius": li.radius, "brightness": li.brightness,
                                   "kind": li.kind}}, lroot)
        b.gltf["extensions"] = {"KHR_lights_punctual": {"lights": defs}}
    b.write(out / f"{name}.glb")
    meta = {
        "name": name, "metres_per_unit": METRES_PER_UNIT, "missing_models": sorted(missing),
        "materials": b.material_bsi,
        "views": [{"id": v.id, "kind": v.kind, "pos": list(to_godot_point(v.pos)),
                   "angs": list(v.angles), "ambient": v.ambient} for v in level.views],
        "lights": [{"id": li.id, "kind": li.kind, "pos": list(to_godot_point(li.pos)),
                    "radius": li.radius, "brightness": li.brightness} for li in level.lights],
        "flats": [{**{k: v for k, v in f.items() if k != "extra"},
                   "pos": list(to_godot_point(f["pos"])) if f.get("pos") else None,
                   "machine": machine_from_extra(f.get("extra", [])), **_item_records(f.get("extra", []))}
                  for f in level.flats],
        "objects": [_object_entry(o) for o in level.objects],
        "texture_coverage": {"faces": faces, "textured": textured},
        "unresolved_textures": sorted(b.unresolved),
        "inferred_textures": [],
    }
    (out / f"{name}.json").write_text(json.dumps(meta, indent=1))
    return meta


def _object_entry(o) -> dict:
    """Every placed object: its glTF node name, kind, solidity and (for movers) door data in Godot
    units. Mover deltas are world-space (the game adds them to the object's position directly)."""
    info = classify(o)
    door = None
    if info.door is not None:
        d = info.door
        door = {"delta_m": [v + 0.0 for v in to_godot_point(d.delta)], "duration_s": d.duration_ms / 1000.0,
                "sound": d.sound, "by_use": d.by_use, "locked": d.locked, "linked": d.linked}
    entry = {"id": o.id, "model": o.model, "node": f"obj{o.id}_{o.model.upper()}", "kind": info.kind,
             "solid": info.solid, "door": door, "machine": machine(o), "extra": o.extra}
    entry.update(_item_records(o.extra))
    from .campaign import sigil_letter
    if sigil_letter(o.model) is not None:
        entry["sigil"] = sigil_letter(o.model)   # a sigil barrier (code 0x24095 -> 0x5B456)
    return entry


def _item_records(extra: list) -> dict:
    """Items held or represented by an object (code 0x26C73): STRU 116 contents, STRU 105 world item,
    STRU 115 potion type."""
    from .items import decode_contents, decode_world_item
    out: dict = {}
    for rec in extra:
        if rec.get("tag") != "STRU":
            continue
        f = {c["tag"]: c for c in rec.get("children", [])}
        raw = bytes.fromhex(f.get("RAWD", {}).get("raw_hex", ""))
        ints = list(struct.unpack(f"<{len(raw) // 4}i", raw[:len(raw) // 4 * 4]))
        kind = f.get("IDNB", {}).get("value")
        if kind == 116 and len(ints) >= 2:
            out.setdefault("contents", []).append(decode_contents(ints))
        elif kind == 105 and len(ints) >= 4:
            out["world_item"] = decode_world_item(ints)
        elif kind == 115 and ints:
            out["potion"] = ints[0]
        elif kind == 110 and ints:
            out["heal"] = ints[0]          # health change, % of the maximum (code 0x4D64C)
        elif kind == 111 and ints:
            out["spell_heal"] = ints[0]    # spell points change, % of the maximum
        elif kind == 108 and raw:
            code = raw.split(b"\0", 1)[0].decode("latin-1").upper()
            if code and "talk" not in out:
                out["talk"] = code         # conversation script code (code, table 0xFE684; first record, 0x583E1)
        elif kind == 114 and ints:
            out["plaque"] = ints[0]        # TEXT.RSC record shown on use (code 0x4DBD2)
        elif kind == 113 and len(raw) >= 6:
            q, a = struct.unpack_from("<H", raw, 0)[0], struct.unpack_from("<H", raw, 4)[0]
            out["riddle"] = [q, a]         # question and answer records (code 0x3CC72)
        elif kind == 107 and ints:
            out["book"] = ints[0]          # the object is a book/scroll item, bk??NNN.txt (code 0x24A6D)
        elif kind == 112 and ints:
            out["scroll"] = ints[0]        # a readable scroll inside the object (code 0x522D7)
        elif kind == 119 and raw:
            out["script_flag"] = raw.split(b"\0", 1)[0].decode("latin-1")   # flag set on first use (code 0x53BA7)
        elif kind == 120:
            out["at_load"] = True          # its links fire when the level loads (code 0x2383C)
        elif kind == 123:
            out["lever"] = True            # one of the level's lever group (code 0x4CADC)
        elif kind == 104 and ints:
            out["dialog_link"] = ints[0]   # fired by a conversation's DIALOGLINK n (code, table 0x100BE4)
        elif kind == 100 and raw:
            from .interiors import decode_interior
            out["interior"] = decode_interior(raw)   # an interior door (code 0x24817, use 0x4D4B7)
        elif kind == 101 and ints:
            from .interiors import START_INDICES
            out["destination"] = ints[0]   # a door destination (code 0x248E6, table 0x3B6B38)
            if ints[0] in START_INDICES:
                out["level_start"] = True  # the player's start instead (code 0x3C338C)
    return out


def read_levels_txt(path: Path) -> dict[str, list[dict]]:
    """LEVELS.TXT: whitespace columns, the display name is everything after column 11.
    Returns {FILE_STEM: [entries]} (one file can appear twice, e.g. DMKK foggy/night)."""
    out: dict[str, list[dict]] = {}
    if not path.is_file():
        return out
    for line in path.read_text("latin-1").splitlines():
        cols = line.split()
        if len(cols) < 12:
            continue
        stem = cols[0].upper().removesuffix(".BS6")
        out.setdefault(stem, []).append({
            "slot": cols[1], "mode": cols[3], "sky": None if cols[4] == "xxxx" else cols[4],
            "haze": cols[5], "nodes": None if cols[7] == "xxxx" else cols[7],
            "columns": cols[:11], "title": " ".join(cols[11:])})
    return out


def export_models(models: BsaArchive, out: Path) -> int:
    out.mkdir(parents=True, exist_ok=True)
    n = 0
    for e in models.entries:
        if not e.name.upper().endswith(".3D"):
            continue
        name = e.name.upper().removesuffix(".3D")
        b = GlbBuilder()
        mesh = b.add_model(name, models.read(e))
        if mesh is None:
            continue
        b.add_node({"name": name, "mesh": mesh})
        b.write(out / f"{name}.glb")
        n += 1
    return n


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("root", type=Path, help="Battlespire install (folder holding GAMEDATA)")
    ap.add_argument("out", type=Path)
    ap.add_argument("levels", nargs="*", help="level names, e.g. L1 DMKK (default: all)")
    ap.add_argument("--models", type=Path, help="also export every model as a .glb here")
    args = ap.parse_args(argv)
    root, out = args.root.resolve(), args.out.resolve()
    if out == root or root in out.parents:
        print("Refusing to write inside the game folder.", file=sys.stderr)
        return 2
    gd = root / "GAMEDATA"
    from .bsa import open_with_loose
    models = open_with_loose(gd / "3D.BSA", ".3d")      # patch 1.5's Dm5-7 levels and models are loose
    levels = open_with_loose(gd / "BS6.BSA", ".bs6")
    wanted = {n.upper().removesuffix(".BS6") for n in args.levels}
    textures = TextureCache(BsaArchive.open(gd / "BSI.BSA"), out / "textures")
    out.mkdir(parents=True, exist_ok=True)
    titles = read_levels_txt(gd / "LEVELS.TXT")
    from .interiors import level_reader
    read_level = level_reader(levels)
    index = []
    failures = 0
    for e in levels.entries:
        if not e.name.upper().endswith(".BS6"):
            continue
        name = e.name.upper().removesuffix(".BS6")
        if wanted and name not in wanted:
            continue
        try:
            meta = export(load_level(levels.read(e)), models, name, out, textures)
            note = f", missing {len(meta['missing_models'])} models" if meta["missing_models"] else ""
            cov = meta["texture_coverage"]
            if cov["faces"]:
                note += f", textures {100 * cov['textured'] / cov['faces']:.1f}%"
            print(f"{name}: ok{note}")
            info = titles.get(name, [])
            # the original's lighting for this level (LEVELS.TXT: far, flags, haze, ambient); levels without a
            # line (unused/test) are full bright with no fog
            from .lighting import AMBIENT_CAP, level_lighting
            # the interiors this level loads into the same world, in the original's order (code 0x234A8)
            from .interiors import load_order
            meta["interiors"] = load_order(name, read_level)
            meta["lighting"] = (level_lighting(info[0]["columns"]) if info and len(info[0]["columns"]) > 6
                                else {"ambient": AMBIENT_CAP, "far": 1000000, "fog_start": 999488, "haze": "555"})
            from .sky import sky_info
            meta["sky"] = sky_info(info[0]) if info else None   # the original's sky plane (or none)
            (out / f"{name}.json").write_text(json.dumps(meta))
            index.append({"name": name, "file": f"{name}.glb",
                          "title": " / ".join(t["title"] for t in info) or None,
                          "slot": info[0]["slot"] if info else None,
                          "mode": info[0]["mode"] if info else None,
                          "has_start": any((f.get("file") or "").lower() == "start"
                                           for f in meta["flats"])})
        except Exception as exc:
            failures += 1
            print(f"{name}: FAILED: {exc}", file=sys.stderr)
    from .lighting import export_flats, haze_png
    flat_files = []
    for e in levels.entries:
        if not e.name.upper().endswith(".BS6"):
            continue
        try:
            flat_files += [f.get("file") for f in load_level(levels.read(e)).flats]
        except Exception as exc:   # a level that failed above: its flats are skipped too, not the whole step
            print(f"{e.name}: flats skipped: {exc}", file=sys.stderr)
    export_flats(BsaArchive.open(gd / "BSI.BSA"), flat_files, out / "flats")
    for haze in sorted(gd.glob("HAZE.*")):
        haze_png(haze.read_bytes(), out / f"haze_{haze.suffix[1:]}.png")
    order = {t[0]["slot"]: k for k, t in enumerate(titles.values())}
    index.sort(key=lambda r: (r["slot"] is None, order.get(r["slot"], 0), r["name"]))
    if not wanted:
        (out / "index.json").write_text(json.dumps(index, indent=1))
    if args.models:
        print(f"models: {export_models(models, args.models.resolve())} written to {args.models}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
