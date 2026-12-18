"""Writes features_room.map (next to this file): a small single-play test room with every map-editor feature (water,
sky and fog, an interior, a sigil and its amulet, a plaque, a riddle, books, path nodes, and in the south hall the
machinery: doors, a button, a lift, triggers, a delay, a teleport, a turning wheel, healing pads, props, items, a
spawn-table creature, lava and an invisible wall), each with a // comment saying what it shows, in TrenchBroom's
Valve 220 format. Our own content: brushes, entity keys, the names of the game's textures and models, and our own
writing for the plaque, riddle and books (features_room_book.txt). No game bytes or game text.

Run: python tools/modkit/examples/make_features_room.py   (the .map is committed; a pytest checks they agree)

Layout (map units = cm, Z up):
  courtyard  x -512..512, y -512..512, walls 320 high, open to the sky (SKY1), grey fog
  pool       x 128..448, y -64..256: 192 deep, the water surface 32 under the floor (func_water)
  north      a corridor (y 544..672) with sigil F in it, to a vault (y 704..960) holding a scroll
  east       a door that the riddle beside it opens, to an alcove holding a book
  west       a door into the cellar, an interior (func_interior) at x 3000: dim, grey fog, ankle-deep water, a creature
  plaque     on the south wall by the start; the amulet of F lies in the south-west corner
  path nodes round the courtyard (none over the pool), up the corridor into the vault, into the south hall
  south      the machine hall (y -1344..-544) through a door in the courtyard's south wall: a lift to a ledge, a
             button and a closet door, a step plate and a delay opening a gate to a teleporter niche, a turning
             wheel, healing pads, a pillar, a torch flame, a barrel to search, a prop plaque, items, a lava pit,
             team starts and a respawn point
"""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from make_ctf_simple import box, entity, point, wall_x  # noqa: E402

T = 32
WALL, FLOOR, TILE = "WALL84", "FLOR29", "TILE14"
CORR_WALL, CORR_FLOOR = "WALL66", "FLOR24"
POOL, DOOR, PLAQUE, WOOD = "WALL59", "DOOR00", "PLAQ01", "WOOD01"
LAVA = "LAVA00"
CELLAR_WALL, CELLAR_FLOOR = "WALL41", "FLOR15"
TEXTURES = sorted({WALL, FLOOR, TILE, CORR_WALL, CORR_FLOOR, POOL, DOOR, PLAQUE, WOOD, CELLAR_WALL, CELLAR_FLOOR, LAVA})
MODELS = ["SIGILF", "BOOK", "SCROLL", "BARRELL", "PLAQ2"]   # the original models the map names

H = 512                                  # the courtyard's half size
HEIGHT = 320
PX0, PX1, PY0, PY1 = 128, 448, -64, 256  # the pool
DEPTH, SURFACE = 192, -32
CELLAR_X, CELLAR_H, CELLAR_HEIGHT = 3000, 256, 256
BOOK_FILE = "features_room_book.txt"

PLAQUE_TEXT = "The Courtyard of Tests. Mind the pool, it is deeper than it looks."
RIDDLE_Q = "I have keys but open no locks.\\nI have space but no room.\\nWhat am I?"
RIDDLE_A = "keyboard, a keyboard"
SCROLL_TEXT = "If you can read this, the sigil let you through.\\nWell done."
PROP_PLAQUE_TEXT = "The Machine Hall. Every switch here does something."
HALL_Y0, HALL_Y1 = -1344, -H - T         # the south hall's inside, south wall to the courtyard's south wall
HALL_DOOR = (256, 384)                   # its door's opening in the courtyard's south wall (x)


def note(text: str) -> str:
    """A // comment line in the .map: TrenchBroom reads them but drops them when it saves the map."""
    return "\n".join("// " + line for line in text.split("\n"))


def noted(text: str, ent: str) -> str:
    return note(text) + "\n" + ent


def wall_y(y0, y1, xa, xb, z0, z1, holes, tex) -> list[str]:
    """A wall across y0..y1 spanning x xa..xb, z z0..z1, with rectangular openings (x0, x1, za, zb)."""
    out = []
    x = xa
    for (h0, h1, za, zb) in sorted(holes):
        if h0 > x:
            out.append(box((x, y0, z0), (h0, y1, z1), tex))
        if za > z0:
            out.append(box((h0, y0, z0), (h1, y1, za), tex))
        if zb < z1:
            out.append(box((h0, y0, zb), (h1, y1, z1), tex, voff=z0))
        x = h1
    if x < xb:
        out.append(box((x, y0, z0), (xb, y1, z1), tex))
    return out


def courtyard() -> tuple[list[str], list[str]]:
    b = [box((-H - T, -H - T, -T), (PX0, H + T, 0), WALL, {"+z": FLOOR}),        # the floor round the pool
         box((PX1, -H - T, -T), (H + T, H + T, 0), WALL, {"+z": FLOOR}),
         box((PX0, -H - T, -T), (PX1, PY0, 0), WALL, {"+z": FLOOR}),
         box((PX0, PY1, -T), (PX1, H + T, 0), WALL, {"+z": FLOOR}),
         # the pool: its bottom and the four sides under the floor
         box((PX0 - T, PY0 - T, -DEPTH - T), (PX1 + T, PY1 + T, -DEPTH), POOL, {"+z": TILE}),
         box((PX0 - T, PY0 - T, -DEPTH), (PX0, PY1 + T, -T), POOL),
         box((PX1, PY0 - T, -DEPTH), (PX1 + T, PY1 + T, -T), POOL),
         box((PX0, PY0 - T, -DEPTH), (PX1, PY0, -T), POOL),
         box((PX0, PY1, -DEPTH), (PX1, PY1 + T, -T), POOL),
         # walls (no roof: the sky shows)
         box((-H - T, -H, 0), (-H, H, HEIGHT), WALL)]
    b += wall_y(-H - T, -H, -H - T, H + T, 0, HEIGHT, [(HALL_DOOR[0], HALL_DOOR[1], 0, 192)], WALL)   # south: the hall
    b += wall_x(H, H + T, -H, H, 0, HEIGHT, [(-64, 64, 0, 192)], WALL)            # east: the riddle door's opening
    b += wall_y(H, H + T, -H - T, H + T, 0, HEIGHT, [(-64, 64, 0, 192)], WALL)    # north: the corridor
    ents = [noted("Single play starts here (one per map). Put it 48 over the floor.",
                  point("info_player_start", 0, -400, 48)),
            noted("WATER: a func_water brush, textured special/skip (never drawn, not solid). Its TOP face is the\n"
                  "level's one water surface (32 under the floor here). The pool's walls are ordinary world brushes.",
                  entity({"classname": "func_water"}, [box((PX0, PY0, -DEPTH), (PX1, PY1, SURFACE), "special/skip")])),
            noted("PLAQUE: a brush that shows its text on the message line when used. \\n starts a new line.",
                  entity({"classname": "func_plaque", "text": PLAQUE_TEXT},
                         [box((-64, -H, 96), (64, -H + 8, 160), PLAQUE)])),
            noted("AMULET: the Sigil Amulet of F. Carrying it, the player walks through sigil F (north corridor).",
                  point("item_world", -440, -440, 16, amulet="f")),
            noted("LIGHT: radius in map units, brightness about 20-60 like the original levels.",
                  point("light", 0, 0, 280, radius="900", brightness="50")),
            noted("COLOURED LIGHT: _color (TrenchBroom's colour picker, \"R G B\" 0-1; 0-255 or #rrggbb also work)\n"
                  "tints the light in modern lighting only: the original lighting has no colour. flicker 1 would\n"
                  "make it flicker like a flame.",
                  point("light", 288, 96, -96, radius="400", brightness="30", _color="0.3 0.6 1"))]
    # the riddle beside the east door, and the door it opens
    ents += [noted("RIDDLE: used, it asks its question. Typing one of the comma-separated answers (any case) fires\n"
                   "its target once: here the door beside it.",
                   entity({"classname": "func_riddle", "question": RIDDLE_Q, "answers": RIDDLE_A, "target": "riddle_door"},
                          [box((H - 8, 96, 64), (H, 160, 144), PLAQUE)])),
             noted("NAMED DOOR: a func_door with a targetname opens only when something targets it (not on use).\n"
                   "With no move key it rises its own height less lip (8). duration is in ms.",
                   entity({"classname": "func_door", "targetname": "riddle_door", "duration": "800"},
                          [box((H + 8, -64, 0), (H + 24, 64, 192), DOOR)]))]
    # the door into the cellar (on the west wall) and where the cellar's door brings the player back
    ents += [noted("INTERIOR DOOR: used, it takes the player to the info_interior_destination it targets (in the\n"
                   "cellar, built far away at x 3000).",
                   entity({"classname": "func_interior_door", "target": "in_cellar"},
                          [box((-H, -64, 0), (-H + 8, 64, 192), DOOR)])),
             noted("Where the cellar's door brings the player back out.",
                   point("info_interior_destination", -400, 0, 48, targetname="out"))]
    return b, ents


def north() -> tuple[list[str], list[str]]:
    """The corridor with the sigil, and the vault behind it."""
    b = [box((-96, H + T, -T), (96, 704, 0), CORR_WALL, {"+z": CORR_FLOOR}),
         box((-96, H + T, 192), (96, 672, 192 + T), CORR_WALL),
         box((-96, H + T, 0), (-64, 672, 192), CORR_WALL), box((64, H + T, 0), (96, 672, 192), CORR_WALL),
         box((-224, 704, -T), (224, 992, 0), CORR_WALL, {"+z": CORR_FLOOR}),
         box((-224, 672, 256), (224, 992, 256 + T), CORR_WALL),
         box((-224, 704, 0), (-192, 992, 256), CORR_WALL), box((192, 704, 0), (224, 992, 256), CORR_WALL),
         box((-192, 960, 0), (192, 992, 256), CORR_WALL)]
    b += wall_y(672, 704, -224, 224, 0, 256, [(-64, 64, 0, 192)], CORR_WALL)
    ents = [noted("SIGIL: a barrier of a letter (a-z). It blocks creatures and knocks the player back, unless the\n"
                  "player carries that letter's amulet.", point("sigil", 0, 608, 64, letter="f")),
            noted("SCROLL: an item_book with scroll 1 and its own text.",
                  point("item_book", 0, 880, 16, text=SCROLL_TEXT, scroll="1")),
            point("light", 0, 832, 200, radius="500", brightness="40")]
    return b, ents


def east() -> tuple[list[str], list[str]]:
    """The alcove behind the riddle door."""
    b = [box((H + T, -160, -T), (832, 160, 0), WALL, {"+z": FLOOR}),
         box((H + T, -160, 192), (832, 160, 192 + T), WALL),
         box((H + T, 128, 0), (800, 160, 192), WALL), box((H + T, -160, 0), (800, -128, 192), WALL),
         box((800, -160, 0), (832, 160, 192), WALL)]
    ents = [noted("BOOK: its text from a .txt next to the map (text_file). A blank line starts a paragraph.",
                  point("item_book", 700, 0, 16, text_file=BOOK_FILE)),
            point("light", 680, 0, 150, radius="400", brightness="40")]
    return b, ents


def cellar() -> list[str]:
    """The interior: its own geometry, light, creature, water, and the door back out."""
    cx, h, ht = CELLAR_X, CELLAR_H, CELLAR_HEIGHT
    room = [box((cx - h - T, -h - T, -T), (cx + h + T, h + T, 0), CELLAR_WALL, {"+z": CELLAR_FLOOR}),
            box((cx - h - T, -h - T, ht), (cx + h + T, h + T, ht + T), CELLAR_WALL, {"-z": TILE}),
            box((cx - h - T, -h - T, 0), (cx - h, h + T, ht), CELLAR_WALL),
            box((cx + h, -h - T, 0), (cx + h + T, h + T, ht), CELLAR_WALL),
            box((cx - h, -h - T, 0), (cx + h, -h, ht), CELLAR_WALL),
            box((cx - h, h, 0), (cx + h, h + T, ht), CELLAR_WALL)]
    return [noted("INTERIOR: these brushes are the cellar (name: 1-8 letters). Everything inside their bounds belongs\n"
                  "to it: its light, water, creature and doors. It has its own ambient and fog. Only the zone the\n"
                  "player is in is drawn.",
                  entity({"classname": "func_interior", "name": "cellar", "ambient": "4096", "fog": "grey"}, room)),
            noted("The cellar's own water: ankle deep (an interior has its own water height).",
                  entity({"classname": "func_water"}, [box((cx - h, -h, -T), (cx + h, h, 16), "special/skip")])),
            point("info_interior_destination", cx + 120, 0, 48, targetname="in_cellar"),
            noted("The way back out (one door outside leads in, one inside leads out).",
                  entity({"classname": "func_interior_door", "target": "out"},
                         [box((cx + h - 8, -64, 0), (cx + h, 64, 192), DOOR)])),
            point("light", cx, 0, 200, radius="500", brightness="40"),
            noted("CREATURE: a monster_spawn with a creature type (number or name). Inside an interior it waits\n"
                  "until the player comes in.", point("monster_spawn", cx - 150, 150, 48, creature="0"))]


def nodes() -> list[str]:
    """Round the courtyard (none over the pool), through the north door, into the vault."""
    pts = [(-384, -384), (0, -384), (384, -384), (-384, 0), (0, 0), (-384, 384), (0, 384), (384, 384)]
    out = [point("path_node", x, y, 0) for x, y in pts]
    out[0] = noted("PATH NODES: on the floor. Each links to its targets and to every node within worldspawn node_range\n"
                   "that it can see (doors don't block). Creatures and bots follow them round obstacles: none over\n"
                   "the pool.", out[0])
    out += [point("path_node", 0, 640, 0), point("path_node", 0, 832, 0)]
    out += [point("path_node", x, y, 0) for x, y in HALL_NODES]
    return out


HALL_NODES = [(320, -680), (-300, -720), (-200, -1150)]


def hall() -> tuple[list[str], list[str]]:
    """The machine hall south of the courtyard: every kind of machinery, props and items."""
    y0, y1 = HALL_Y0, HALL_Y1
    lx0, lx1, ly0, ly1 = -96, 96, -1000, -904           # the lava pit
    b = [box((-H - T, y0 - T, -T), (lx0, y1, 0), WALL, {"+z": FLOOR}),     # the floor round the lava pit
         box((lx1, y0 - T, -T), (H + T, y1, 0), WALL, {"+z": FLOOR}),
         box((lx0, y0 - T, -T), (lx1, ly0, 0), WALL, {"+z": FLOOR}),
         box((lx0, ly1, -T), (lx1, y1, 0), WALL, {"+z": FLOOR}),
         box((lx0, ly0, -56), (lx1, ly1, -24), WALL, {"+z": LAVA}),          # lava, 24 deep: you can step out
         box((-H - T, y0 - T, HEIGHT), (H + T, y1, HEIGHT + T), WALL),        # the roof
         box((-H - T, y0, 0), (-H, y1, HEIGHT), WALL), box((H, y0, 0), (H + T, y1, HEIGHT), WALL)]
    b += wall_y(y0 - T, y0, -H - T, H + T, 0, HEIGHT, [(-64, 64, 0, 192)], WALL)   # south: the teleporter niche
    # the niche behind the gate
    b += [box((-96, y0 - 128, -T), (96, y0 - T, 0), WALL, {"+z": FLOOR}),
          box((-96, y0 - 128, 192), (96, y0 - T, 192 + T), WALL),
          box((-96, y0 - 128, 0), (-64, y0 - T, 192), WALL), box((64, y0 - 128, 0), (96, y0 - T, 192), WALL),
          box((-96, y0 - 160, -T), (96, y0 - 128, 192 + T), WALL)]
    # the ledge the lift goes up to (west), and the closet (south-east)
    b += [box((-H, y0, 0), (-320, -1056, 160), WALL, {"+z": FLOOR}),
          box((256, y0, 0), (272, -1168, HEIGHT), WALL),                     # the closet's west side
          box((272, -1184, 192), (H, -1168, HEIGHT), WALL)]                   # above its door
    b += [box((272, -1184, 0), (352, -1168, 192), WALL), box((448, -1184, 0), (H, -1168, 192), WALL)]

    ents = [
        noted("USE DOOR: a func_door with no targetname opens on use and closes on the next use. sound is a\n"
              "sound id (an original sound by number).",
              entity({"classname": "func_door", "duration": "700", "sound": "114"},
                     [box((HALL_DOOR[0], -H - T + 8, 0), (HALL_DOOR[1], -H - 8, 192), DOOR)])),
        noted("LIFT: a func_plat moves when stood on. move \"x y z\" is how far (here up 152, to the ledge's top).",
              entity({"classname": "func_plat", "move": "0 0 152", "duration": "1500"},
                     [box((-320, -1184, 0), (-256, -1120, 8), WOOD)])),
        noted("INVISIBLE WALL: special/clip is solid and never drawn (a railing on the ledge's edge).",
              entity({"classname": "func_wall"}, [box((-320, y0, 160), (-312, -1184, 240), "special/clip")])),
        noted("RANDOM ITEM: item_world random magic (or weapon) rolls the item when the level loads.",
              point("item_world", -440, -1250, 176, random="magic")),
        noted("BUTTON: used, it fires its targets (here the closet door).",
              entity({"classname": "func_button", "target": "closet_door"},
                     [box((288, -1168, 64), (320, -1164, 96), WOOD)])),
        noted("ONE-WAY DOOR: move slides it sideways. once 1 means it never closes again.",
              entity({"classname": "func_door", "targetname": "closet_door", "move": "96 0 0", "once": "1"},
                     [box((352, -1180, 0), (448, -1172, 192), DOOR)])),
        noted("SPAWN TABLE CREATURE: a monster_spawn with no creature key is rolled from worldspawn's creatures\n"
              "table (four types) with its chance.", point("monster_spawn", 400, -1250, 48)),
        noted("STEP PLATE: trigger_step fires its targets when stood on (a floor brush). Here it starts a delay.",
              entity({"classname": "trigger_step", "target": "gate_delay"},
                     [box((-32, -800, 0), (32, -736, 4), WOOD)])),
        noted("DELAY: trigger_delay waits delay ms, then fires its targets (the gate, 2 seconds later).",
              point("trigger_delay", 0, -768, 40, targetname="gate_delay", target="gate", delay="2000")),
        noted("GATE: a named door. lip is how much of it stays showing when it has risen.",
              entity({"classname": "func_door", "targetname": "gate", "lip": "16", "duration": "1200"},
                     [box((-64, y0 - 24, 0), (64, y0 - 8, 192), DOOR)])),
        noted("TELEPORT: trigger_touch is an unseen solid (special/trigger) that fires its targets when bumped.\n"
              "Targeting an info_teleport_destination makes it a teleport (back to the courtyard).",
              entity({"classname": "trigger_touch", "target": "tele_back"},
                     [box((-48, y0 - 120, 0), (48, y0 - 104, 128), "special/trigger")])),
        point("info_teleport_destination", -300, -300, 48, targetname="tele_back"),
        noted("TURNING WHEEL: func_rotating turns round its pivot, the brush textured special/origin. axis x, y or z\n"
              "(map axes), speed in degrees a second (negative turns the other way).",
              entity({"classname": "func_rotating", "axis": "x", "speed": "45"},
                     [box((496, -1000, 96), (H, -872, 224), WOOD),
                      box((496, -944, 152), (H, -928, 168), "special/origin")])),
        noted("HEALING PAD: func_heal changes health by a percent of the maximum when touched, stood on or used.",
              entity({"classname": "func_heal", "health": "25"}, [box((-200, -720, 0), (-136, -656, 8), TILE)])),
        noted("MAGIC PAD: spell_points the same way. only single (or multi) keeps any machine to that kind of game.",
              entity({"classname": "func_heal", "spell_points": "50", "only": "single"},
                     [box((-100, -720, 0), (-36, -656, 8), TILE)])),
        noted("FUNC_WALL: plain geometry as its own object (a pillar).",
              entity({"classname": "func_wall"}, [box((160, -900, 0), (224, -836, HEIGHT), CORR_WALL)])),
        noted("FLAT: misc_flat draws a sprite by name (a torch flame), with a light beside it.",
              point("misc_flat", 160, y0 + 8, 176, sprite="flmw00")),
        point("light", 160, y0 + 64, 200, radius="500", brightness="40"),
        point("light", -300, -800, 260, radius="700", brightness="40"),
        point("light", 300, -1000, 260, radius="700", brightness="40"),
        noted("CONTAINER: a prop_model (an original model by name) with contents is searched with use. List the\n"
              "items with a semicolon between them, each a number or a name (0 is the Dagger, 22 the arrows, and\n"
              "names work too). :n after one adds a magic record.",
              point("prop_model", 400, -640, 0, model="barrell", contents="0; 22")),
        noted("PROP PLAQUE: a prop_model with text is a plaque too (question / answers make it a riddle, door_to an\n"
              "interior door). angle turns it (degrees).",
              point("prop_model", -H + 8, -900, 120, model="plaq2", angle="90", text=PROP_PLAQUE_TEXT)),
        noted("ITEMS: item is a number or a name (2 is the Long Sword), a potion by kind (40 spell points, 39 water breathing, else the spell\n"
              "it casts by number + 1), a random weapon.",
              point("item_world", 160, -620, 16, item="2")),
        point("item_world", 200, -620, 16, potion="40"),
        point("item_world", 240, -620, 16, random="weapon"),
        noted("TEAM STARTS and a RESPAWN POINT: blue starts are also co-op and deathmatch starts. Respawn points\n"
              "are for deathmatch and team games. A single play test ignores them.",
              point("info_player_blue", -400, -620, 48)),
        point("info_player_red", -340, -620, 48),
        point("info_player_respawn", -280, -620, 48),
    ]
    return b, ents


def build_map() -> str:
    world: list[str] = []
    ents: list[str] = []
    for part in (courtyard(), north(), east()):
        world += part[0]
        ents += part[1]
    ents += cellar() + nodes()
    hb, he = hall()
    world += hb
    ents += he
    ws = noted("WORLDSPAWN: the map's settings. mode N = campaign style (single play, co-op, team), D deathmatch,\n"
               "C capture the flag. title and code (4 letters) name it, play picks which level's rules and loot,\n"
               "sky and sky_height, fog (black, grey or blue), far and fog_start, ambient (0-16128), node_range for\n"
               "the path nodes. creatures (four types) and chance are the spawn table. listed 0 keeps this sample out of\n"
               "the multiplayer map lists: open it with Run > Launch.",
               entity({"classname": "worldspawn", "mapversion": "220", "title": "Feature Room", "mode": "N",
                       "listed": "0", "code": "FEAT", "play": "1", "sky": "SKY1", "sky_height": "600", "fog": "grey", "far": "3000",
                       "fog_start": "1500", "ambient": "8000", "node_range": "512", "creatures": "0 0 0 0",
                       "chance": "100"}, world))
    head = note("Game: Battlespire\nFormat: Valve") + "\n" + note(
        "Feature Room: the modkit's sample map, one of every map-editor feature.\n"
        "Courtyard: water, sky and fog, plaque, riddle door. North: sigil and scroll. East: book. West: the cellar\n"
        "interior. South: the machine hall. Written by make_features_room.py. TrenchBroom drops comments when it saves.")
    return head + "\n" + "\n".join([ws] + ents) + "\n"


def main() -> None:
    (HERE / "features_room.map").write_text(build_map())


if __name__ == "__main__":
    main()
