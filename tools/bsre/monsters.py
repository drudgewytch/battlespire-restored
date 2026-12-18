"""Monsters: spawn points in levels and creature definitions read from the player's own GAME.EXE.

Found in the game:
- `monster1`/`monster2` flats are spawn points. STRU 108 = conversation script code (e.g. "sk1"),
  STRU 106 = two numbers (meaning not decoded), STRU 116 = carried items (10000 + item number).
- Spawns with a code always appear, as the creature named by that script. Spawns without one appear
  with the level's spawn chance (last number on the level's LEVELS.TXT line) as one of four creatures
  from a per-level table (chosen at random).
- Creature table: 16 records of 206 bytes: name, then int32 fields (8 attributes in character-sheet
  order at +0x20; +0x44 most likely health). Sprite table: one 799-byte record per creature listing
  its BSI files (walk/attack/third set x5 facings, death).
Nothing from GAME.EXE is stored in the repo: tables are read from the install when converting.
"""
from __future__ import annotations

import struct
from dataclasses import dataclass, field
from pathlib import Path

from .bsa import BsaArchive
from .le import LeImage
from .level import Level, load_level
from .nodes import nodes_json, parse_nodes

CREATURE_RECORD = 0xCE
SPRITE_RECORD = 0x31F
CREATURES = 16
LEVEL_TABLE_ADDR = 0xE80A1   # GOG GAME.EXE; validated on read (4 creature numbers per level)


@dataclass(frozen=True)
class MonsterSpawn:
    id: int
    pos: tuple[int, int, int]
    code: str | None
    setting: tuple[int, ...] | None   # STRU 106 override record (int32s), see spawn_json
    loot: list   # STRU 116 contents and STRU 112 scrolls


@dataclass
class MonsterDef:
    index: int
    name: str
    sprite_prefix: str
    sprites: list[str]
    stats: dict = field(default_factory=dict)
    source: dict = field(default_factory=dict)


def _fields(node: dict) -> dict:
    return {c["tag"]: c for c in node.get("children", [])}


def spawns(level: Level) -> list[MonsterSpawn]:
    gnrl = next(n for n in level.tree if n["tag"] == "GNRL")
    out = []
    for g in gnrl["children"]:
        if g["tag"] != "FLAS":
            continue
        for f in g["children"]:
            d = _fields(f)
            if d.get("FILN", {}).get("value", "").lower() not in ("monster1", "monster2"):
                continue
            code, setting, loot, seen_code = None, None, [], False
            for s in (c for c in f["children"] if c["tag"] == "STRU"):
                k = _fields(s)
                raw = bytes.fromhex(k.get("RAWD", {}).get("raw_hex", ""))
                kind = k.get("IDNB", {}).get("value")
                if kind == 108 and not seen_code:
                    # code: one {id, code} entry per record (0x24A9F); the lookup returns the first (0x583E1)
                    seen_code = True
                    code = raw.split(b"\0", 1)[0].decode("latin-1") or None
                elif kind == 106 and len(raw) >= 8:
                    setting = struct.unpack_from(f"<{len(raw) // 4}i", raw)
                elif kind == 112 and len(raw) >= 4:
                    # code (0x24BB7 -> 0x522D7): a Scroll with this id put in the object, the spawn's own inventory
                    # as STRU 116's loot (0x24C83 -> 0x26C73, the same object); dropped with it on death
                    loot.append({"kind": "scroll", "id": struct.unpack_from("<i", raw)[0]})
                elif kind == 116 and len(raw) >= 8:
                    from .items import decode_contents
                    loot.append(decode_contents(struct.unpack_from(f"<{len(raw) // 4}i", raw)))
            out.append(MonsterSpawn(d["IDNB"]["value"], tuple(d["POSI"]["value"]), code, setting, loot))
    return out


def _exe(game_dir: Path) -> LeImage:
    return LeImage.open(Path(game_dir) / "GAME.EXE")


def _find_table(img: LeImage, first: bytes, second: bytes, stride: int) -> int:
    for o in img.objects:
        start = 0
        while (k := o.data.find(first, start)) >= 0:
            if o.data[k + stride:k + stride + len(second)] == second:
                return o.base + k
            start = k + 1
    raise ValueError(f"table starting with {first!r} not found in GAME.EXE")


def parse_creature(rec: bytes, index: int, files: list[str]) -> MonsterDef:
    """One creature-table record (offsets are code)."""
    name = rec[:32].split(b"\0", 1)[0].decode("latin-1")
    ints = list(struct.unpack_from(f"<{(CREATURE_RECORD - 32) // 4}i", rec, 32))
    sp, hp, skill_all, flag = struct.unpack_from("<4i", rec, 0x40)
    attack = list(struct.unpack_from("<3i", rec, 0x8A))      # damage min, max, skill id
    mass = struct.unpack_from("<h", rec, 0x7C)[0]           # knockback mass (code, 0x439B8)
    prefix = files[0][:-7] if files else ""
    stats = {"attributes": ints[0:8], "health": hp, "spell_points": sp, "skill_all": skill_all,
             "flag": flag, "attack": attack, "mass": mass, "raw": ints}
    source = {"attributes": "code", "health": "code", "spell_points": "code", "skill_all": "code",
              "flag": "code (meaning guessed: wants to talk)", "attack": "code", "raw": "code"}
    return MonsterDef(index, name, prefix, files, stats, source)


def load_defs(game_dir: Path) -> list[MonsterDef]:
    img = _exe(game_dir)
    base = _find_table(img, b"Scamp\0", b"Vermai\0", CREATURE_RECORD)
    sbase = _find_table(img, b"smpw00.bsi\0", b"verw00.bsi\0", SPRITE_RECORD)
    defs = []
    for k in range(CREATURES):
        rec = img.read(base + k * CREATURE_RECORD, CREATURE_RECORD)
        srec = img.read(sbase + k * SPRITE_RECORD, SPRITE_RECORD)
        files = [t.decode("latin-1") for t in srec.split(b"\0") if t.lower().endswith(b".bsi")]
        defs.append(parse_creature(rec, k, files))
    return defs


def creature_json(d: MonsterDef) -> dict:
    """What the Godot side needs to build a creature (character.gd creature())."""
    s = d.stats
    return {"index": d.index, "name": d.name, "sprite_prefix": d.sprite_prefix, "attributes": s["attributes"],
            "health": s["health"], "spell_points": s["spell_points"], "skill_all": s["skill_all"],
            "flag": s["flag"], "attack": s["attack"], "mass": s["mass"]}


ID_STEP = 100000   # port: an interior's ids are moved up by ID_STEP x (its index + 1), as game/scripts/interiors.gd


def interior_spawns(order: list[dict], spawns_of) -> list[tuple[str, MonsterSpawn]]:
    """The monster1/2 flats of each interior in load order (`order` from interiors.load_order), as (interior name,
    spawn) with the spawn's id moved by the interior's offset. Code: interiors load inside the level load (0x234A8)
    before the spawn pass (0x461BE), so their flats join the same list with the same rules; the original keeps ids
    unique by moving each file's up by the previous base + its highest id + 100 (0x234C0, 0x2539A), so a STRU 106
    lookup by id (0x469D8) never mixes files."""
    from dataclasses import replace
    out = []
    for i, z in enumerate(order):
        name = str(z["name"]).upper()
        for s in spawns_of(name) or []:
            out.append((name, replace(s, id=s.id + ID_STEP * (i + 1))))
    return out


OVERRIDES = ["speed", "strength", "spell_points", "health", "skill_all"]


def spawn_json(spawns_: list[MonsterSpawn], code_creature: dict[str, int], table: list[int], chance: int) -> dict:
    """A level's spawn points in Godot axes, with coded spawns resolved to a creature index.
    Uncoded spawns pick from `table` at random with `chance` percent (done at level start)."""
    from .level import to_godot_point
    out = []
    for s in spawns_:
        rec = list(s.setting or ())
        # code: [0] unknown (1-3), [1..5] speed, strength, spell points, health, all skills (0 = keep the
        # creature's own), [6] starting AI state (0 = the default 9; L1's talkers have 13 = wait)
        overrides = {k: rec[i] for i, k in enumerate(OVERRIDES, 1) if i < len(rec) and rec[i]}
        start = rec[6] if len(rec) > 6 and rec[6] else 9
        out.append({"id": s.id, "pos": [round(v, 4) for v in to_godot_point(s.pos)], "code": s.code,
                    "setting": list(s.setting) if s.setting else None, "loot": list(s.loot),
                    "creature": code_creature.get(s.code.lower()) if s.code else None,
                    "start_state": start, "overrides": overrides})
    return {"table": list(table), "chance": chance, "spawns": out}


def level_creatures(game_dir: Path, level_number: int) -> list[MonsterDef]:
    """The four creatures an uncoded spawn can become on this level (one is picked at random)."""
    img = _exe(game_dir)
    row = list(img.read(LEVEL_TABLE_ADDR + 4 * level_number, 4))
    head = img.read(LEVEL_TABLE_ADDR, 4 * 9)
    if any(b >= CREATURES for b in head):
        raise ValueError("per-level creature table not where expected in this GAME.EXE")
    defs = load_defs(game_dir)
    return [defs[i] for i in row]


def spawn_chance(game_dir: Path, level_name: str) -> int:
    """Percent chance an uncoded spawn appears: the last number on the level's LEVELS.TXT line."""
    from .export_level import read_levels_txt
    info = read_levels_txt(Path(game_dir) / "GAMEDATA" / "LEVELS.TXT").get(level_name.upper(), [])
    if not info:
        raise KeyError(level_name)
    return int(info[0]["columns"][10])


def creature_for_code(txt: BsaArchive, code: str, defs: list[MonsterDef]) -> MonsterDef:
    """The creature a conversation script belongs to: the first word of its <code>T.TXT title line."""
    raw = txt.read(code.upper() + "T.TXT").decode("latin-1")
    first = next(line for line in raw.splitlines() if line.strip())
    word = first.split()[0].strip()
    for d in defs:
        if d.name.split()[0].lower() == word.lower():
            return d
    raise KeyError(f"{code}: creature {word!r} not in the creature table")


def _level_row(img: LeImage, name: str) -> list[int]:
    """The level's four-creature table row, or [] where the level has no number or the row is invalid."""
    from .campaign import play_number_for
    n = play_number_for(img, name)   # code: indexed by the play number, not the file's number
    if n is None:
        return []
    row = list(img.read(LEVEL_TABLE_ADDR + 4 * n, 4))
    return row if all(b < CREATURES for b in row) else []


def _read_ci(path: Path) -> bytes:
    """Read a file whose name case may differ (GAMEDATA mixes NODES.L1 and nodes.m4)."""
    for p in path.parent.iterdir():
        if p.name.lower() == path.name.lower():
            return p.read_bytes()
    raise FileNotFoundError(path)


def export_monsters(game_dir: Path, out: Path) -> list[str]:
    """Write out/creatures.json and out/<LEVEL>.json (spawns) for every level in LEVELS.TXT."""
    import json
    from .export_level import read_levels_txt
    game_dir, out = Path(game_dir), Path(out)
    out.mkdir(parents=True, exist_ok=True)
    gd = game_dir / "GAMEDATA"
    defs = load_defs(game_dir)
    (out / "creatures.json").write_text(json.dumps([creature_json(d) for d in defs], indent=1))
    img = _exe(game_dir)
    from .bsa import open_with_loose
    bs6, txt = open_with_loose(gd / "BS6.BSA", ".bs6"), BsaArchive.open(gd / "TXT.BSA")
    have = {e.name.upper() for e in bs6.entries}
    written = []
    for name, info in read_levels_txt(gd / "LEVELS.TXT").items():
        if f"{name}.BS6" not in have:
            continue
        sp = spawns(load_level(bs6.read(f"{name}.BS6")))
        codes = {}
        for s in sp:
            if s.code and s.code.lower() not in codes:
                try:
                    codes[s.code.lower()] = creature_for_code(txt, s.code, defs).index
                except (KeyError, StopIteration):
                    codes[s.code.lower()] = None
        cols = info[0]["columns"] if info else []
        chance = int(cols[10]) if len(cols) > 10 else 100
        j = spawn_json(sp, codes, _level_row(img, name), chance)
        # code (0x584C6 / 0xF1CC6): a talker without its own STRU 108 code uses the level's default for its type
        from .talk import read_codes
        from .campaign import play_number_for
        n = play_number_for(img, name)
        j["talk_defaults"] = read_codes(img)["level_defaults"].get(str(n), {}) if n else {}
        j["play_number"] = n
        j["activation"] = int(cols[8]) if len(cols) > 8 and cols[8].isdigit() else 1500  # code default 1500
        nodes_file = gd / info[0]["nodes"] if info and info[0].get("nodes") else None
        j["nodes"] = nodes_json(parse_nodes(_read_ci(nodes_file))) if nodes_file else []
        # The interiors' own spawns, a separate key (builds without ignore it), each with its interior
        from .interiors import level_reader, load_order
        read = level_reader(bs6)
        isp = interior_spawns(load_order(name, read), lambda n: spawns(read(n)) if read(n) is not None else [])
        for _, s in isp:
            if s.code and s.code.lower() not in codes:
                try:
                    codes[s.code.lower()] = creature_for_code(txt, s.code, defs).index
                except (KeyError, StopIteration):
                    codes[s.code.lower()] = None
        ij = spawn_json([s for _, s in isp], codes, [], chance)["spawns"]
        for e, (zone, _) in zip(ij, isp):
            e["zone"] = zone
        j["interior_spawns"] = ij
        (out / f"{name}.json").write_text(json.dumps(j))
        written.append(name)
    return written
