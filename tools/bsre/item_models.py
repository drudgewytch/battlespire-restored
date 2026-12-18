"""Item models for the inventory screen.

GAME.EXE loads one world model per item template at start-up (0x5152F: template +0x33 indexes the model-name
table 0xEFD89) and the 26 sigil amulet models sigila.3d..sigilz.3d (x and y load sigilz). The inventory draws
an item's model in its slot (0x51030) at a distance from the model's header radius, so the radius is kept
in the index. Output: <out>/<MODEL>.glb (textured, like the weapons), <out>/textures/, <out>/index.json:
  {"models": {NAME: {"file", "radius_m", "floor_m"}}, "by_type": [NAME or null per template],
   "sigils": [26 NAMEs], "materials": {glTF material name: {"bsi", "frame"}}}
floor_m is how far the model reaches below its origin (the largest XnGine y, which points down), so a world
item can rest on the floor; "materials" lets the level shader light the models when they lie in a level
(world_items.gd), as level_lighting.gd does with a level's own "materials".
"""
from __future__ import annotations

import json
import math
from pathlib import Path

SIGIL_COUNT = 26


def sigil_model(magic_id: int) -> str:
    """Model of a sigil amulet (id 9001-9052): k = id - 9001, minus 26 when above 25 (code 0x52430); letter
    k, with x and y loading sigilz (code 0x515A4)."""
    k = magic_id - 9001
    if k > 25:
        k -= 26
    c = chr(ord("a") + k)
    if c in "xy":
        c = "z"
    return f"SIGIL{c.upper()}"


def _stem(model_file: str) -> str:
    return model_file.upper().removesuffix(".3D")


def export_item_models(models, bsi_archive, templates: list[dict], out) -> dict:
    """Write each template's model (and the sigil models) as GLB; return and write the index."""
    from .b3d import parse_3d
    from .export_level import GlbBuilder
    from .level import METRES_PER_UNIT, MODEL_FIXED
    from .textures import TextureCache
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    tex = TextureCache(bsi_archive, out / "textures")
    have = {e.name.upper() for e in models.entries}
    index: dict = {"models": {}, "by_type": [], "sigils": [], "materials": {}}

    def export(name: str) -> str | None:
        if name in index["models"]:
            return name
        if name + ".3D" not in have:
            return None
        raw = models.read(name + ".3D")
        b = GlbBuilder(tex)
        mesh = b.add_model(name, raw)
        if mesh is None:
            return None
        b.add_node({"name": name, "mesh": mesh})
        b.write(out / f"{name}.glb")
        index["materials"].update(b.material_bsi)
        m = parse_3d(raw)
        r = m.radius or max((math.sqrt(x * x + y * y + z * z) for x, y, z in m.points), default=0)
        low = max((y for _, y, _ in m.points), default=0)
        index["models"][name] = {"file": f"{name}.glb", "radius_m": r / MODEL_FIXED * METRES_PER_UNIT,
                                 "floor_m": max(0, low) / MODEL_FIXED * METRES_PER_UNIT}
        return name

    for t in templates:
        index["by_type"].append(export(_stem(str(t.get("model", "")))))
    index["sigils"] = [export(sigil_model(9001 + k)) for k in range(SIGIL_COUNT)]
    (out / "index.json").write_text(json.dumps(index, indent=1))
    return index


def export_all(game_dir, out) -> dict:
    """Read the item templates from GAME.EXE and export their models from 3D.BSA."""
    from .bsa import BsaArchive
    from .items import read_item_tables
    from .le import LeImage
    gd = Path(game_dir) / "GAMEDATA"
    templates = read_item_tables(LeImage.open(Path(game_dir) / "GAME.EXE"))["templates"]
    return export_item_models(BsaArchive.open(gd / "3D.BSA"), BsaArchive.open(gd / "BSI.BSA"), templates, out)
