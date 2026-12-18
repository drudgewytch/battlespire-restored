"""Creature sprites: export each animation's frames per facing, plus the facing rule.

Layout found in the game: a creature's sprites are BSI files named <prefix><anim letter><facing 00-04>.BSI, one file
per animation and facing, holding all its frames: w = walk, a = attack, s = third set (probably spell/shoot), d =
death (one facing). Facings: 00 front, 01 front three-quarter, 02 side profile, 03 back three-quarter, 04 back; the
other side is the same art mirrored.
"""
from __future__ import annotations

import json
import math
from pathlib import Path

from .bsi import parse_bsi

ANIMS = {"w": "walk", "a": "attack", "s": "special", "d": "death"}


def facing_for_angle(angle: float) -> tuple[int, bool]:
    """Stored facing and mirror flag for a viewer standing at `angle` (radians, counter-clockwise
    from the monster's front). Sectors are 45 degrees wide, centred on the eight directions."""
    sector = int(math.floor((angle % (2 * math.pi)) / (math.pi / 4) + 0.5)) % 8
    return (sector, False) if sector <= 4 else (8 - sector, True)


def key_index(pix: bytes, w: int, h: int) -> int:
    """(see the code)"""
    if w < 3 or h < 3 or len(pix) < w * h:
        return 0
    border = list(pix[0:w]) + list(pix[(h - 1) * w:h * w]) + [pix[y * w] for y in range(1, h - 1)] \
        + [pix[y * w + w - 1] for y in range(1, h - 1)]
    best = max(set(border), key=border.count)
    if best != 0 and border.count(best) >= len(border) // 2 and border.count(0) * 10 < len(border):
        return best
    return 0


def export_sprite_set(bsi_archive, prefix: str, out: Path, anims: dict | None = None, rekey: bool = False) -> dict:
    """Write every frame as <prefix>_<anim>_<facing>_<frame>.png and <prefix>.json describing them.
    anims: file letter -> animation name (default: the creatures' ANIMS). rekey: find each image's see-through byte
    (key_index; the player figures only: a creature's own border colours, the Wraith's blended 62, are its art)."""
    from PIL import Image
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    names = {e.name.upper() for e in bsi_archive.entries}
    meta: dict = {"prefix": prefix, "anims": {}}
    for letter, anim in (ANIMS if anims is None else anims).items():
        facings = []
        for f in range(5):
            name = f"{prefix.upper()}{letter.upper()}{f:02d}.BSI"
            if name not in names:
                break
            img = parse_bsi(bsi_archive.read(name))[0]
            h = img.header
            frames = max(h.frames, 1)
            pix = img.pixels()
            pal = img.palette_rgb()
            key = key_index(pix, h.width, h.height) if img.masked and rekey else 0
            if img.masked:
                pal = list(pal)
                pal[key] = (0, 0, 0)   # no key colour in transparent pixels (filtering fringes)
            files = []
            for k in range(frames):
                im = Image.frombytes("P", (h.width, h.height), pix[k * h.width * h.height:(k + 1) * h.width * h.height])
                im.putpalette([c for rgb in pal for c in rgb])
                fname = f"{prefix}_{anim}_{f}_{k}.png"
                im.save(out / fname, transparency=key) if img.masked else im.save(out / fname)
                files.append(fname)
            facings.append({"frames": files, "size": [h.width, h.height], "offset": [h.xoffset, h.yoffset],
                            "scale": h.u8_11[2], "scale_word": h.u8_11[2] | (h.u8_11[3] << 8), "timing": h.u6,
                            "blend": h.u7})   # u7 != 0: drawn through a blend table (2 = TINT.002: Ghost, Wraith)
        if facings:
            meta["anims"][anim] = facings
    (out / f"{prefix}.json").write_text(json.dumps(meta, indent=1))
    return meta


# Remote players in network games (GAME.EXE 0x5D598; sprite table 0xE4239 records 16-19): one set list per team
# colour and sex, r = red, b = blue, ma = male, fe = female. Each has eleven sets A B C D E J R S T W Z x 5 facings
# (the red female's C is missing from BSI.BSA). Exported with the set letter as the animation name; which set plays
# for which state is the game's rule (remote_player.gd).
PLAYER_SETS = ["rma", "rfe", "bma", "bfe"]
PLAYER_LETTERS = "abcdejrstwz"


def export_player_sets(bsi_archive, out: Path) -> dict:
    """The four remote-player figures as <prefix>.json + PNGs, animations named by set letter."""
    return {p: export_sprite_set(bsi_archive, p, out, {c: c for c in PLAYER_LETTERS}, rekey=True) for p in PLAYER_SETS}


# First-person weapons are textured 3D models (GAME.EXE names them: edagger.3d, ebataxe.3d, ...).
WEAPON_MODELS = ["edagger", "eloswrd", "ebrdswrd", "eclaymo", "ebataxe", "ewaraxe", "emace",
                 "ebow", "exbow", "ejav", "estaff", "espear", "earrow", "epunch",
                 "jumper"]   # the jump landing marker (textured, like the weapons)
HUD_IMAGES = ["PANEL", "ENGY01", "ENGY02", "PUNCH0", "LINE00",   # panel, vials, fist, bow aim icon
              "SNEK00"]   # the sneak icon (0x12E47, positions from the code in menus.json "sheet" "snek")


def export_weapon_models(models, bsi_archive, names: list[str], out: Path) -> list[str]:
    """Write each first-person weapon model as <NAME>.glb with real textures (out/textures/)."""
    from .export_level import GlbBuilder
    from .textures import TextureCache
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    tex = TextureCache(bsi_archive, out / "textures")
    have = {e.name.upper() for e in models.entries}
    written = []
    for n in names:
        key = n.upper()
        if key + ".3D" not in have:
            continue
        b = GlbBuilder(tex)
        mesh = b.add_model(key, models.read(key + ".3D"))
        if mesh is None:
            continue
        b.add_node({"name": key, "mesh": mesh})
        b.write(out / f"{key}.glb")
        written.append(key)
    return written


EFFECT_IMAGES = ["BLOD90", "BLOD00", "TWINKLE"]   # hit blood (GAME.EXE spawns blod90.bsi on a hit); sigil dispel


def export_hud(bsi_archive, out: Path) -> dict:
    """HUD art: every sub-image and frame as <NAME>_<image>_<frame>.png, and hud.json with each image's
    screen offset (on the game's 640x480 HUD layout), size, frames and frame timing (ms)."""
    return _export_images(bsi_archive, HUD_IMAGES, out, "hud.json")


def export_effects(bsi_archive, out: Path) -> dict:
    """Effect sprites (hit blood) the same way, with effects.json."""
    return _export_images(bsi_archive, EFFECT_IMAGES, out, "effects.json")


def _export_images(bsi_archive, names: list[str], out: Path, json_name: str) -> dict:
    from PIL import Image
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    meta: dict = {}
    for n in names:
        entries = []
        for k, img in enumerate(parse_bsi(bsi_archive.read(n + ".BSI"))):
            h = img.header
            pix, pal = img.pixels(), img.palette_rgb()
            if img.masked:
                pal = [(0, 0, 0)] + pal[1:]
            files = []
            for f in range(max(h.frames, 1)):
                im = Image.frombytes("P", (h.width, h.height), pix[f * h.width * h.height:(f + 1) * h.width * h.height])
                im.putpalette([c for rgb in pal for c in rgb])
                fname = f"{n}_{k}_{f}.png"
                im.save(out / fname, transparency=0) if img.masked else im.save(out / fname)
                files.append(fname)
            entries.append({"offset": [h.xoffset, h.yoffset], "size": [h.width, h.height], "frames": files,
                            "timing": h.u6, "scale_word": h.u8_11[2] | (h.u8_11[3] << 8)})
        meta[n] = entries
    (out / json_name).write_text(json.dumps(meta, indent=1))
    return meta
