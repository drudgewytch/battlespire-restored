"""  <out>/textures/battlespire/<BSI>.png   frame 0 of every converted level texture (the player's own data)
  <out>/textures/special/*.png           clip, skip, trigger, origin, water, blood, sky (drawn here)
  <out>/models/<NAME>.obj, .mtl            every converted model, for prop_model's preview (default pose, map units)
  <games>/Battlespire/                   GameConfig.cfg, Battlespire.fgd (creature and item names filled from the
                                         converted data), CompilationProfiles.cfg, GameEngineProfiles.cfg

  <out>/examples/                       the example maps (tools/modkit/examples) to open and change

<out> is TrenchBroom's "Game Path" for Battlespire; <games> is TrenchBroom's own games folder
(%APPDATA%/TrenchBroom/games when TrenchBroom has been run, else <out>/games to copy by hand). Nothing written
here goes into git. From a release package the game runs this with its bundled Python, its converted data, its own
executable and its user folder (--python, --build, --game-exe, --user-dir), so TrenchBroom's Compile and Launch
need nothing else installed.
"""
from __future__ import annotations

import json
import re
import shutil
import sys
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[2]     # tools/, or converter/app/ in a package (the same layout)
TEMPLATES = TOOLS / "modkit" / "trenchbroom"
EXAMPLES = TOOLS / "modkit" / "examples"
SPECIAL_COLOURS = {"clip": (255, 128, 0), "skip": (110, 110, 110), "trigger": (255, 90, 0), "origin": (40, 90, 255),
                   "water": (40, 80, 170), "blood": (110, 8, 6),   # water / blood: func_water brushes, seen in the editor
                   "sky": (70, 130, 220)}   # sky: drawn in game as the level's sky (blue, white clouds)


def _write_icon(dest: Path, build: Path | None = None) -> None:
    """TrenchBroom's game list icon (GameConfig "icon"), 32 x 32: the game's gold icon the conversion made from the
    player's install (build/branding/icon.png, bsre/branding.py), else none (TrenchBroom shows its own)."""
    from PIL import Image
    src = Path(build) / "branding" / "icon.png" if build is not None else None
    if src is not None and src.is_file():
        Image.open(src).convert("RGBA").resize((32, 32), Image.LANCZOS).save(dest)


def _fgd(build: Path | None) -> str:
    text = (TEMPLATES / "Battlespire.fgd").read_text()
    if build is None:
        return text
    cp, ip = build / "monsters" / "creatures.json", build / "items" / "items.json"
    if cp.is_file():
        rows = json.loads(cp.read_text())
        choices = ['\t\t"" : "From the spawn table"'] + [
            f'\t\t"{int(r.get("index", i))}" : "{_q(r.get("name", i))}"' for i, r in enumerate(rows)]
        block = ('\tcreature(choices) : "Creature (empty: rolled from the map\'s spawn table)" : "" =\n\t[\n'
                 + "\n".join(choices) + "\n\t]")
        text = _replace_block(text, "@CREATURES@", block)
    if ip.is_file():
        rows = json.loads(ip.read_text()).get("templates", [])
        choices = [f'\t\t"{int(r.get("index", i))}" : "{_q(r.get("name", i))}"' for i, r in enumerate(rows)]
        block = '\titem(choices) : "Item" : "0" =\n\t[\n' + "\n".join(choices) + "\n\t]"
        text = _replace_block(text, "@ITEMS@", block)
    return text


def win_path(p) -> str:
    """A path as Windows programs (TrenchBroom, the game) see it: /mnt/<drive>/... from WSL becomes <DRIVE>:/..."""
    m = re.match(r"^/mnt/([a-zA-Z])/(.*)$", str(p).replace("\\", "/"))
    return f"{m.group(1).upper()}:/{m.group(2)}" if m else str(p)


def _q(s) -> str:
    return str(s).replace('"', "'")


def _replace_block(text: str, marker: str, block: str) -> str:
    pat = re.compile(r"[ \t]*// " + re.escape(marker) + r".*?\n(.*?)[ \t]*// @END@\n", re.S)
    return pat.sub(lambda m: block + "\n", text, count=1)


def _special_png(path: Path, kind: str) -> None:
    from PIL import Image
    c = SPECIAL_COLOURS[kind]
    im = Image.new("RGBA", (64, 64), c + (255,))
    px = im.load()
    for y in range(64):
        for x in range(64):
            if kind in ("clip", "trigger") and (x + y) % 16 < 4:
                px[x, y] = (40, 40, 40, 255)
            elif kind == "skip" and (x // 16 + y // 16) % 2:
                px[x, y] = (150, 150, 150, 255)
            elif kind == "origin" and (abs(x - 31.5) < 3 or abs(y - 31.5) < 3):
                px[x, y] = (255, 255, 255, 255)
            elif kind in ("water", "blood") and (y + (x // 16) * 4) % 16 < 2:
                px[x, y] = tuple(min(255, v + 40) for v in c) + (255,)   # ripples
            elif kind == "sky" and any(((x - cx + 32) % 64 - 32) ** 2 / 144 + ((y - cy + 32) % 64 - 32) ** 2 / 16 < 1
                                       for cx, cy in ((14, 14), (24, 11), (46, 44), (36, 46))):
                px[x, y] = (235, 240, 250, 255)   # puffy clouds (tiles seamlessly)
    im.save(path)


def trenchbroom_games() -> Path | None:
    from .__main__ import appdata
    root = appdata()
    p = root / "TrenchBroom" if root else None
    return p / "games" if p and p.is_dir() else None


def _copy_examples(out: Path) -> Path:
    """The example maps (and their book text) into <out>/examples, where TrenchBroom's Open finds them."""
    dst = out / "examples"
    dst.mkdir(parents=True, exist_ok=True)
    for p in sorted(EXAMPLES.glob("*")) if EXAMPLES.is_dir() else []:
        if p.is_file() and p.suffix.lower() in (".map", ".txt", ".md"):
            shutil.copyfile(p, dst / p.name)
    return dst


def write_setup(build: Path, out: Path, games: Path, game_cmd: str, python: str, user: Path | None = None) -> dict:
    build, out, games = Path(build), Path(out), Path(games)
    tex_out = out / "textures" / "battlespire"
    tex_out.mkdir(parents=True, exist_ok=True)
    n = 0
    src = build / "levels" / "textures"
    for shade in sorted(src.glob("*.shade.json")) if src.is_dir() else []:
        name = shade.name[:-len(".shade.json")]
        png = src / f"{name}_0.png"
        if png.is_file():
            shutil.copyfile(png, tex_out / f"{name}.png")
            n += 1
    spec = out / "textures" / "special"
    spec.mkdir(parents=True, exist_ok=True)
    for kind in SPECIAL_COLOURS:
        _special_png(spec / f"{kind}.png", kind)
    gdir = games / "Battlespire"
    gdir.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(TEMPLATES / "GameConfig.cfg", gdir / "GameConfig.cfg")
    _write_icon(gdir / "Icon.png", build)
    (gdir / "Battlespire.fgd").write_text(_fgd(build))
    params = f'-m bsre.modkit compile "${{MAP_DIR_PATH}}/${{MAP_FULL_NAME}}" --build "{win_path(build)}"'
    if user is not None:   # the game's own user folder: the compiled map lands in its mods/maps
        params += f' --user-dir "{win_path(user)}"'
    compile_task = {"enabled": True, "type": "tool", "tool": python, "treatNonZeroResultCodeAsError": True,
                    "parameters": params}
    (gdir / "CompilationProfiles.cfg").write_text(json.dumps(
        {"profiles": [{"name": "Battlespire Restored", "workdir": win_path(TOOLS), "tasks": [compile_task]}],
         "version": 1}, indent=1))
    (gdir / "GameEngineProfiles.cfg").write_text(json.dumps(
        {"profiles": [{"name": "Battlespire Restored", "path": game_cmd[0] if isinstance(game_cmd, list) else game_cmd,
                       "parameters": (game_cmd[1] + " " if isinstance(game_cmd, list) and game_cmd[1] else "")
                       + "-- --test-map=${MAP_BASE_NAME}"}], "version": 1}, indent=1))
    examples = _copy_examples(out)
    previews = write_model_previews(build, out)
    return {"textures": n, "games": gdir, "out": out, "examples": examples, "models": previews}


def _glb(path: Path) -> tuple[dict, bytes]:
    import struct
    data = path.read_bytes()
    n = struct.unpack_from("<I", data, 12)[0]
    j = json.loads(data[20:20 + n])
    o = 20 + n
    m = struct.unpack_from("<I", data, o)[0] if o + 8 <= len(data) else 0
    return j, data[o + 8:o + 8 + m]


def _accessor(j: dict, binb: bytes, i: int) -> list:
    import struct
    a = j["accessors"][i]
    bv = j["bufferViews"][a["bufferView"]]
    width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3}[a["type"]]
    fmt = {5126: "f", 5125: "I", 5123: "H"}[a["componentType"]]
    start = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    flat = struct.unpack_from(f"<{a['count'] * width}{fmt}", binb, start)
    return [flat[k * width:(k + 1) * width] for k in range(a["count"])] if width > 1 else list(flat)


_SIZES: dict[str, tuple[int, int]] = {}


def _png_size(path: Path) -> tuple[int, int]:
    key = str(path)
    if key not in _SIZES:
        from PIL import Image
        with Image.open(path) as im:
            _SIZES[key] = im.size
    return _SIZES[key]


def write_model_previews(build: Path, out: Path) -> int:
    """TrenchBroom previews: every converted model as <out>/models/<NAME>.obj + .mtl, in prop_model's usual pose in the
    original levels (compile.natural_pose, as prop_model) in map units, written as TrenchBroom reads OBJ files, its
    faces textured with the TrenchBroom texture set. Made from the player's own converted data on their machine;
    never shared."""
    from ..level import godot_rotation
    from ..textures import decode_name
    from ..export_level import PLACEHOLDER_UV
    from .compile import MPU, _Q, _mul, natural_pose
    src, dest = Path(build) / "models", Path(out) / "models"
    if not src.is_dir():
        return 0
    dest.mkdir(parents=True, exist_ok=True)
    n = 0
    for glb in sorted(src.glob("*.glb")):
        name = glb.stem
        m = _mul(_Q, godot_rotation(tuple(natural_pose(build, name))))   # the model's usual pose (as prop_model)
        try:
            j, binb = _glb(glb)
            lines, mats, base = [f"mtllib {name}.mtl"], set(), 1
            for mesh in j.get("meshes", []):
                for pr in mesh.get("primitives", []):
                    at = pr["attributes"]
                    pos = _accessor(j, binb, at["POSITION"])
                    uv = _accessor(j, binb, at["TEXCOORD_0"]) if "TEXCOORD_0" in at else [(0.0, 0.0)] * len(pos)
                    idx = _accessor(j, binb, pr["indices"]) if "indices" in pr else list(range(len(pos)))
                    md = j["materials"][pr.get("material", 0)] if j.get("materials") else {}
                    mat = md.get("name", "")
                    tex = decode_name(int(mat[4:])).upper() if mat.startswith("tex_") and mat[4:].isdigit() else ""
                    if not tex or not (Path(out) / "textures" / "battlespire" / f"{tex}.png").is_file():
                        # a plain-colour face (or a texture the set lacks): its own colour
                        rgb = (md.get("pbrMetallicRoughness", {}).get("baseColorFactor") or [0.6, 0.6, 0.6])[:3]
                        tex = "COLOUR_%02X%02X%02X" % tuple(int(max(0.0, min(1.0, c)) * 255) for c in rgb)
                    elif "baseColorTexture" not in md.get("pbrMetallicRoughness", {}):
                        # (chests' broken textures): an untextured model's UVs are on the converter's 128 x 128
                        # placeholder scale; brought to the texture's own size, as the original levels show it
                        tw, th = _png_size(Path(out) / "textures" / "battlespire" / f"{tex}.png")
                        uv = [(t[0] * PLACEHOLDER_UV / tw, t[1] * PLACEHOLDER_UV / th) for t in uv]
                    mats.add(tex)
                    lines.append(f"usemtl {tex}")
                    for p in pos:
                        v = [sum(m[r][c] * p[c] for c in range(3)) / MPU for r in range(3)]
                        # TrenchBroom's model loader reads an OBJ file's (a, b, c) as the map's (c, a, b) (
                        # test map: Y-up, then a quarter turn about z), so the map's (x, y, z) is written (y, z, x)
                        lines.append("v %.3f %.3f %.3f" % (v[1], v[2], v[0]))
                    for t in uv:
                        lines.append("vt %.5f %.5f" % (t[0], 1.0 - t[1]))
                    for k in range(0, len(idx) - 2, 3):
                        a, b, c = (idx[k] + base, idx[k + 1] + base, idx[k + 2] + base)
                        lines.append(f"f {a}/{a} {b}/{b} {c}/{c}")
                    base += len(pos)
            (dest / f"{name}.obj").write_text("\n".join(lines) + "\n")
            def mtl(t: str) -> str:
                if t.startswith("COLOUR_"):
                    r, g, b = (int(t[7 + 2 * i:9 + 2 * i], 16) / 255 for i in range(3))
                    sw = dest / "colours" / f"{t}.png"   # TrenchBroom wants a diffuse image for every material
                    if not sw.is_file():
                        from PIL import Image
                        sw.parent.mkdir(parents=True, exist_ok=True)
                        Image.new("RGB", (4, 4), tuple(int(t[7 + 2 * i:9 + 2 * i], 16) for i in range(3))).save(sw)
                    return f"newmtl {t}\nKd {r:.3f} {g:.3f} {b:.3f}\nmap_Kd colours/{t}.png\n"
                return f"newmtl {t}\nKd 1 1 1\nmap_Kd ../textures/battlespire/{t}.png\n"
            (dest / f"{name}.mtl").write_text("".join(mtl(t) for t in sorted(mats)))
            n += 1
        except (OSError, KeyError, ValueError, IndexError):
            continue   # a model that can't be read just has no preview
    return n


def add_parser(sub) -> None:
    s = sub.add_parser("setup")
    s.add_argument("--build", help="the converted data (default: the repo's build/)")
    s.add_argument("--out", help="TrenchBroom's Game Path (default: <user folder>/mods/trenchbroom)")
    s.add_argument("--games", help="TrenchBroom's games folder (default: %%APPDATA%%/TrenchBroom/games, else <out>/games)")
    s.add_argument("--game-exe", help="the remaster's executable (default: the Godot console build in C:/Godot)")
    s.add_argument("--game-args", default=None, help="arguments before `--` (default for the Godot build: --path <game>)")
    s.add_argument("--game-project", help="the project folder for an editor binary (--game-args becomes --path \"DIR\")")
    s.add_argument("--python", default=sys.executable, help="the Python that runs the compiler")
    s.add_argument("--user-dir", help="the game's user folder (default: found under APPDATA)")
    s.add_argument("--json", action="store_true", help="stdout: one JSON result line (the game's map tools)")


def run(a) -> int:
    from .__main__ import DEFAULT_BUILD, REPO, user_dir
    build = Path(a.build) if a.build else DEFAULT_BUILD
    if not (build / "levels" / "textures").is_dir():
        msg = f"No converted level textures in {build}: run the Battlespire Restored installer again to set up your Battlespire."
        print(msg)
        a.report = {"result": "error", "message": msg}
        return 1
    u = Path(a.user_dir) if getattr(a, "user_dir", None) else user_dir()
    out = Path(a.out) if a.out else ((u / "mods" / "trenchbroom") if u else REPO / "build" / "trenchbroom")
    games = Path(a.games) if a.games else (trenchbroom_games() or out / "games")
    exe = a.game_exe or "C:/Godot/Godot_v4.7.2-stable_win64_console.exe"
    if a.game_args is not None:
        args = a.game_args
    elif getattr(a, "game_project", None):
        args = f'--path "{win_path(a.game_project)}"'
    else:
        args = "" if a.game_exe else f'--path "{win_path(REPO / "game")}"'
    r = write_setup(build, out, games, [exe, args], a.python, u)
    print(f"wrote {r['textures']} textures to {out / 'textures'} and the game folder {r['games']}")
    print(f"In TrenchBroom: Preferences > Battlespire > Game Path = {out}")
    a.report = {"result": "ok", "textures": r["textures"], "game_path": str(out), "games": str(r["games"]),
                "games_found": a.games is not None or trenchbroom_games() is not None,
                "examples": str(r["examples"])}
    return 0
