"""Rebuild every generated asset from a Battlespire install in one go.

Usage: python -m bsre.refresh "C:/GOG Games/Battlespire" [build_dir] build_dir/extract/ raw files + PNG/OBJ/JSON
conversions (bsre.extract) build_dir/levels/ one .glb + .json per level, plus index.json (bsre.export_level);
floor_hazards.json (bsre.hazards); level_flow.json (bsre.flow); water.json, water2.png, water_001.png (bsre.water)
build_dir/models/ one .glb per model, for the viewer's model browser build_dir/sprites/ creature sprite frames +
<prefix>.json (facings, frames, scale) build_dir/weapons/ first-person weapon models (.glb, textured);
build_dir/hud/: HUD art + hud.json; build_dir/weapons/combat.json: swing tables, skill advancement tables
build_dir/items/ item tables, magic.json (magic item records, artifacts), inventory screen art, models/
                       doll/ (the portrait's worn-item overlays, inventory hotspots and tooltips) build_dir/talk/
                       conversation scripts, talk codes and item-flag rules (scripts/codes/rules.json), talking-head
                       clips (flc/<CLIP>/) and voice WAVs from the CD image (voice/) build_dir/text/ TEXT.RSC
                       records, the game's fonts (atlases), books, book art, macro names build_dir/monsters/
                       creatures.json (stats read from GAME.EXE) + <LEVEL>.json spawn points build_dir/videos/ the
                       CD image's Smacker videos: <NAME>/ frame PNGs + clip.json + audio.wav, videos.json,
                       captions.json (the intro's captions, read from GAME.EXE) build_dir/spells/ spells.json (31
                       templates, school/delivery tables, creature spell lists) + spell sprites; ui.json (spellbook
                       bar, Command Bar and dialog hotspots, strings) + ui/ (their art) build_dir/sounds/ SPIRE.SND
                       as <id>.wav + sounds.json (rate, length), triggers.json (GAME.EXE sound tables)
                       build_dir/music/ the CD music (the install's MUSIC/TrackNN.ogg, copied) build_dir/menus/
                       front end, options bar, SCREEN SIZE, CONTROLS and help art (ui/), menus.json (button tables,
                       tooltips, default keys, key names, strings, help page counts), fade.bin (FADE.DAT)
                       build_dir/menus/ creation.json (creation screens, strings, cost tables, faces) + ui/ art
                       build_dir/classes/ the install's classes (GAMEDATA/CLASSnnn.SCL, cloud_saves overlay) as
                       classNNN.json + index.json build_dir/menus/ multi.json + multi_images.json (the multiplayer
                       screens); levels/maps.json (the map list) build_dir/automap/ automap.json (table 0xF1083, the
                       Exit hotspot, the L2 split) + MAPnnn.png (map art, MAP030 the parchment) build_dir defaults
                       to <repo>/build, which git ignores. Safe to re-run; files are overwritten. --release: only
                       what the game reads (RELEASE_STEPS): extract writes png/ only (no raw/, json/, obj/).
"""
from __future__ import annotations

import sys
from pathlib import Path
from typing import Callable

from . import export_level, extract

REPO = Path(__file__).resolve().parents[2]


# Each step: fn(game_root, build) -> int | None (a non-zero int marks the run failed). The order is the run order.

def step_extract(root: Path, build: Path, png_only: bool = False) -> int:
    print(f"== extracting to {build / 'extract'}")
    return extract.main([str(root), str(build / "extract")] + (["--png-only", "--strict"] if png_only else []))


def step_extract_release(root: Path, build: Path) -> int:
    return step_extract(root, build, png_only=True)


def step_levels(root: Path, build: Path) -> int:
    print(f"== exporting levels to {build / 'levels'}")
    return export_level.main([str(root), str(build / "levels"), "--models", str(build / "models")])


def step_sprites(root: Path, build: Path) -> None:
    print(f"== exporting creature sprites, weapons and HUD to {build}")
    from .bsa import BsaArchive
    from .monsters import load_defs
    from .sprites import WEAPON_MODELS, export_hud, export_sprite_set, export_weapon_models
    gd = root / "GAMEDATA"
    bsi = BsaArchive.open(gd / "BSI.BSA")
    for d in load_defs(root):
        export_sprite_set(bsi, d.sprite_prefix, build / "sprites")
    from .sprites import export_player_sets
    export_player_sets(bsi, build / "sprites")   # the remote-player figures
    export_weapon_models(BsaArchive.open(gd / "3D.BSA"), bsi, WEAPON_MODELS, build / "weapons")
    export_hud(bsi, build / "hud")
    from .sprites import export_effects
    export_effects(bsi, build / "effects")


def step_monsters(root: Path, build: Path) -> None:
    from .monsters import export_monsters
    print(f"== exporting creatures and spawn points to {build / 'monsters'}")
    export_monsters(root, build / "monsters")


def step_items(root: Path, build: Path) -> None:
    from .bsa import BsaArchive
    from .items import export_items
    export_items(root, build / "items")
    from .magic_items import export_magic
    export_magic(root, build / "items")   # magic item records, artifacts, messages
    from .sprites import _export_images
    bsi = BsaArchive.open(root / "GAMEDATA" / "BSI.BSA")
    _export_images(bsi, ["CHAR12", "POINT0", "POINT1"] + [f"FILT{n:02d}" for n in range(6)], build / "items",
                   "inventory.json")   # inventory art, dim arrows, the lit filter tabs
    from .item_models import export_all as export_item_models_all
    export_item_models_all(root, build / "items" / "models")   # models drawn in the inventory slots
    from .doll import export_doll
    export_doll(root, build / "items" / "doll")   # the portrait's worn-item overlays, inventory hotspots
    from .combat_tables import export_combat_tables
    export_combat_tables(root, build / "weapons")


def step_talk(root: Path, build: Path) -> None:
    from .talk import export_talk_data
    print(f"== exporting conversation scripts to {build / 'talk'}")
    export_talk_data(root, build / "talk")


def step_talk_clips(root: Path, build: Path) -> None:
    from .bsa import BsaArchive
    from .flc import export_talk_clips
    from .cdimage import export_voice
    from .sprites import _export_images
    print("== exporting talking heads and voice (voice only if the install has the CD image)")
    export_talk_clips(root, build / "talk" / "flc")
    export_voice(root, build / "talk" / "voice")
    bsi = BsaArchive.open(root / "GAMEDATA" / "BSI.BSA")
    _export_images(bsi, ["COVR00"], build / "talk", "cover.json")   # covers Exit while a line is active


def step_level_data(root: Path, build: Path) -> None:
    from .sky import export_skies
    export_skies(root, build / "levels" / "sky")
    from .campaign import export_campaign
    export_campaign(root, build / "levels")
    from .hazards import export_hazards
    export_hazards(root, build / "levels")   # the floor textures that burn the player
    from .flow import export_flow
    export_flow(root, build / "levels")   # level-flow names: exit floors, the talk flag, final videos
    from .water import export_water
    export_water(root, build / "levels")   # water heights, the surface texture and its blend table


def step_text(root: Path, build: Path) -> None:
    from .text import export_text
    print(f"== exporting text, fonts and books to {build / 'text'}")
    export_text(root, build / "text")


def step_spells(root: Path, build: Path) -> None:
    from .spells import export_spells
    print(f"== exporting spells to {build / 'spells'}")
    export_spells(root, build / "spells")


def step_videos(root: Path, build: Path) -> None:
    from .smacker import export_videos
    print(f"== exporting videos to {build / 'videos'} (only if the install has the CD image)")
    export_videos(root, build / "videos")
    from .captions import export_captions
    export_captions(root, build / "videos")   # the intro's captions (GAME.EXE), drawn over STORY


def step_sounds(root: Path, build: Path) -> None:
    from .sound import export_all as export_sound
    print(f"== exporting sounds and music to {build / 'sounds'}, {build / 'music'}")
    export_sound(root, build)


def step_menus(root: Path, build: Path) -> None:
    from .menus import export_menus
    print(f"== exporting menus to {build / 'menus'}")
    export_menus(root, build / "menus", build / "levels" / "flats")
    from .menus import export_saveload
    export_saveload(root, build / "menus")   # the SAVE / LOAD screens
    from .creation import export_creation
    export_creation(root, build / "menus")   # the creation screens


def step_classes(root: Path, build: Path) -> None:
    from .classes import export_classes
    print(f"== exporting classes to {build / 'classes'}")
    export_classes(root, build / "classes")   # the CHOOSE CLASS list


def step_automap(root: Path, build: Path) -> None:
    from .automap import export_automap
    print(f"== exporting the automap to {build / 'automap'}")
    export_automap(root, build / "automap")


def step_multi(root: Path, build: Path) -> None:
    from .multi import export_multi
    print(f"== exporting the multiplayer screens to {build / 'menus'} and the map list to {build / 'levels'}")
    export_multi(root, build / "menus", build / "levels")   # tables, strings, art, maps.json


def step_branding(root: Path, build: Path) -> None:
    from .branding import make_icon
    print(f"== making the game's icon (the original's, in gold) in {build / 'branding'}")
    make_icon(root, build / "branding")


Step = Callable[[Path, Path], "int | None"]

STEPS: list[tuple[str, Step]] = [
    ("extract", step_extract),
    ("levels", step_levels),
    ("sprites", step_sprites),
    ("monsters", step_monsters),
    ("items", step_items),
    ("talk", step_talk),
    ("talk_clips", step_talk_clips),
    ("level_data", step_level_data),
    ("text", step_text),
    ("spells", step_spells),
    ("videos", step_videos),
    ("sounds", step_sounds),
    ("menus", step_menus),
    ("classes", step_classes),
    ("automap", step_automap),
    ("multi", step_multi),
    ("branding", step_branding),
]

# A player's conversion: only what the game reads (extract's png/; no raw/, json/, obj/).
RELEASE_STEPS: list[tuple[str, Step]] = [
    (label, step_extract_release if label == "extract" else fn) for label, fn in STEPS]


def run_steps(root: Path, build: Path, steps: list[tuple[str, Step]]) -> int:
    rc = 0
    for _label, fn in steps:
        rc |= fn(root, build) or 0
    return rc


def main(argv=None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0 if argv else 2
    release = "--release" in argv
    argv = [a for a in argv if a != "--release"]
    root = Path(argv[0])
    build = Path(argv[1]) if len(argv) > 1 else REPO / "build"
    return run_steps(root, build, RELEASE_STEPS if release else STEPS)


if __name__ == "__main__":
    sys.exit(main())
