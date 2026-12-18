"""The multiplayer screens and the map catalogue, read from the player's install. Nothing from the game is stored in
the repo.

- out/multi.json: the button tables (23-byte records with a parallel tooltip table, as menus.py) of MULT09, the
  create and join lists (MULT06 art), DETH00, MULT07, MULT08, MULT03, MULT04 and both MULT10 rooms; the strings the
  screens print, each read at its own address; the art names. Kept out of menus.json because build/ is shared by
  every branch's worktree.
- out/ui/: the pictures (MULT03-MULT10, DETH00, DEON/DEOF, GLOW, NEWPLAY, the team frames, CHATBAR, SYNCH00,
  BLOCKED, the flags, TALY00, FREEZE) with multi_images.json.
- levels/maps.json: one manifest per LEVELS.TXT row (the original's level list), with the SHA-256 of the row's
  exported .glb and .json; rows whose level was not exported are listed with "present": false (Dm5-7 sit loose
  in GAMEDATA, not in BS6.BSA: export_level reads them since 126, bsa.open_with_loose).
"""
from __future__ import annotations

import hashlib
import json
import struct
from pathlib import Path

from .lighting import level_lighting
from .menus import decode_table
from .spells import _ptr_text, _text

# name: (button table, count, tooltip table), code addresses (the counts are the menu calls')
TABLES = {
    "MULT09": (0xEE046, 4, 0xE881D),     # game type
    "MULT06": (0xEE0A2, 2, 0xE882D),     # create: pick a level
    "DETH00": (0xEE399, 11, 0xE8BA1),    # limits
    "MULT07": (0xEE0D0, 11, 0xE8835),    # options
    "JOIN": (0xEE1CD, 2, 0xE8861),       # the join list (MULT06 art)
    "MULT08": (0xEE1FB, 3, 0xE8869),     # password
    "MULT03": (0xEE257, 1, 0xE8875),     # waiting
    "MULT04": (0xEE240, 1, 0xE8879),     # denied
    "MULT10": (0xEE26E, 12, 0xE887D),    # the pre-game chat room (the table's 13th record is zero)
    "MULT10G": (0xEE496, 10, 0xE891D),   # the in-game chat room
}
# strings the screens print: key -> ("ptr", pointer slot) or ("lit", text address)
STRINGS = {
    "no_game_selected": ("ptr", 0xE88C9), "pick_a_game": ("ptr", 0xE88CD), "no_games": ("ptr", 0xE88D1),
    "no_level_selected": ("ptr", 0xE88D5), "choose_level": ("ptr", 0xE88D9), "need_name": ("ptr", 0xE88DD),
    "enter_a_name": ("ptr", 0xE88E1), "no_password": ("ptr", 0xE88E5),
    "denied0": ("ptr", 0xE88E9), "denied1": ("ptr", 0xE88ED), "denied2": ("ptr", 0xE88F1),
    "denied3": ("ptr", 0xE88F5), "denied4": ("ptr", 0xE88F9),
    "info_name": ("ptr", 0xE88FD), "info_team": ("ptr", 0xE8901), "info_coop": ("ptr", 0xE8905),
    "info_points": ("ptr", 0xE8909), "info_dm": ("lit", 0xD5F7B),
    "not_your_player": ("ptr", 0xE890D), "now_red": ("ptr", 0xE8911), "now_blue": ("ptr", 0xE8915),
    "waiting_others": ("ptr", 0xE894D),
    "points_char": ("ptr", 0xE88AD), "points_allowed": ("ptr", 0xE88B1), "points_5000": ("ptr", 0xE88B5),
    "points_net": ("ptr", 0xE88B9), "points_single": ("ptr", 0xE88BD), "points_only": ("ptr", 0xE88C1),
    "points_still": ("ptr", 0xE88C5), "choose_level_char": ("ptr", 0xE8981),
    "status_error": ("ptr", 0xE8991), "status_joining": ("ptr", 0xE8995), "status_name": ("ptr", 0xE8999),
    "status_gender": ("ptr", 0xE899D), "status_race": ("ptr", 0xE89A1), "status_face": ("ptr", 0xE89A5),
    "status_class": ("ptr", 0xE89A9), "status_modifying": ("ptr", 0xE89AD), "status_loading": ("ptr", 0xE89B1),
    "status_chatting": ("ptr", 0xE89B5), "status_going_back": ("ptr", 0xE89B9), "status_ready": ("ptr", 0xE89BD),
    "status_chatting_game": ("ptr", 0xE89C1), "status_dead": ("ptr", 0xE89C5), "status_finished": ("ptr", 0xE89C9),
    "booted": ("ptr", 0xE8A25), "reconnected": ("ptr", 0xE8A2D), "left": ("ptr", 0xE8A31),
    "blue_team": ("ptr", 0xE8C95), "red_team": ("ptr", 0xE8C99),
    "red_default": ("lit", 0xD6CAD), "blue_default": ("lit", 0xD6CBA),
    "net_init_failed": ("lit", 0xD5F0B), "net_init_hint": ("lit", 0xD5F36),
    "network_play": ("lit", 0xD09C9), "no_monsters": ("ptr", 0xE8C85), "team_name_prompt": ("ptr", 0xE8BCD),
    "you_see": ("ptr", 0xE8AF1), "slain": ("ptr", 0xE89CD),   # a click on a remote player (0x4D09E); UserDeath
    # The shared world and the co-op flow
    "takes": ("ptr", 0xE8A19), "drops": ("ptr", 0xE8A1D), "grabbed": ("ptr", 0xE8A61),   # 0x5FD12, 0x60033, 0x67A77
    "no_talk": ("ptr", 0xE8919), "teleport_blocked": ("ptr", 0xE8945), "boat_taken": ("ptr", 0xE8AD1),
    "see_what": ("ptr", 0xE891D), "no_dm_peek": ("ptr", 0xE8955), "no_peeking": ("ptr", 0xE8959),
    "player_slain": ("ptr", 0xE89ED), "finished_level": ("ptr", 0xE8A21),
    "level_complete": ("ptr", 0xE8CAD), "winner": ("ptr", 0xE8CA1), "teams_tied": ("ptr", 0xE8CA5),
    "team_wins": ("ptr", 0xE8CA9), "end_game": ("ptr", 0xE8799),                         # the tally (0x5E530)
    "score": ("lit", 0xD6DB3), "monster_kills": ("lit", 0xD6DB9), "player_kills": ("lit", 0xD6DC7),
    # The limits (0x5EE01 warnings, 0x5F311 start lines) and the kill lines (0x5F538)
    "minutes_left": ("ptr", 0xE8BD1), "one_minute": ("ptr", 0xE8BE5),
    "start_time": ("ptr", 0xE8C3D), "start_points": ("ptr", 0xE8C41), "start_kills": ("ptr", 0xE8C45),
    "start_free": ("ptr", 0xE8C49), "you": ("ptr", 0xE89D1),
    "kill_you0": ("ptr", 0xE89D5), "kill_you1": ("ptr", 0xE89D9), "kill_you2": ("ptr", 0xE89DD),
    "kill_you3": ("ptr", 0xE89E1), "kill_other0": ("ptr", 0xE89E5), "kill_other1": ("ptr", 0xE89E9),
    "kill_other2": ("ptr", 0xE89ED), "kill_other3": ("ptr", 0xE89F1),
    # Capture the flag (0x4DC7C use, 0x629D8 receivers, 0x4E10A / 0x5D7F8 drops, 0x5F04E auto return, 0x65556
    # reminder); index 0 = the blue flag, 1 = the red
    "flag_auto0": ("ptr", 0xE8BE9), "flag_auto1": ("ptr", 0xE8BED),
    "flag_stolen0": ("ptr", 0xE8BF1), "flag_stolen1": ("ptr", 0xE8BF5),
    "flag_returned_by0": ("ptr", 0xE8BF9), "flag_returned_by1": ("ptr", 0xE8BFD),
    "flag_captured_by0": ("ptr", 0xE8C01), "flag_captured_by1": ("ptr", 0xE8C05),
    "flag_has_yours": ("ptr", 0xE8C09), "flag_ethereal": ("ptr", 0xE8C0D),
    "flag_you_returned1": ("ptr", 0xE8C11), "flag_grabbed": ("ptr", 0xE8C15), "flag_safe": ("ptr", 0xE8C19),
    "flag_you_have1": ("ptr", 0xE8C1D), "flag_you_returned0": ("ptr", 0xE8C21), "flag_you_have0": ("ptr", 0xE8C25),
    "flag_own_stolen": ("ptr", 0xE8C29), "flag_you_captured1": ("ptr", 0xE8C2D),
    "flag_you_captured0": ("ptr", 0xE8C31), "flag_you_lost1": ("ptr", 0xE8C35), "flag_you_lost0": ("ptr", 0xE8C39),
    "flag_lost_by1": ("ptr", 0xE8BDD), "flag_lost_by0": ("ptr", 0xE8BE1),
    # a creature's death in a network game (0x5F68F, rand() % 4): the local killer, or another one within hearing
    "coop_kill0": ("ptr", 0xE89F5), "coop_kill1": ("ptr", 0xE89F9), "coop_kill2": ("ptr", 0xE89FD),
    "coop_kill3": ("ptr", 0xE8A01), "coop_hear0": ("ptr", 0xE8A05), "coop_hear1": ("ptr", 0xE8A09),
    "coop_hear2": ("ptr", 0xE8A0D), "coop_hear3": ("ptr", 0xE8A11),
    "boat_you": ("ptr", 0xE8ACD), "boat_other": ("ptr", 0xE8AC9),   # 0x4D899 / 0x62885
    "rip_row": ("ptr", 0xE8C9D),        # the spellbook's row for the network game's Dispel Sigil (0x2A329)
    "no_markers": ("ptr", 0xE898D),     # the level has no network start markers (0x5DD34)
}
# The level-start goal lines (0x5F311, co-op and team games on campaign rows): a switch on play number - 1
# (`mov eax, [0xDA43A]; dec eax` at 0x5F40F, the jump table at 0x5F428); each case loads its lines with
# `mov eax, [ptr]; call` pairs.
GOAL_SWITCH = 0x5F40F
GOAL_JUMP = 0x5F428
SENTINEL = ("choose_level", "Choose a level to play on")   # checked by length only below, not stored
STATUS_KEYS = ["status_error", "status_joining", "status_name", "status_gender", "status_race", "status_face",
               "status_class", "status_modifying", "status_loading", "status_chatting", "status_going_back",
               "status_ready", "status_chatting_game", "status_dead", "status_finished"]   # table 0x5E207, 0-14
IMAGES = ["MULT03", "MULT04", "MULT05", "MULT06", "MULT07", "MULT08", "MULT09", "MULT10", "DETH00",
          "DEON00", "DEON01", "DEON02", "DEOF00", "DEOF01", "DEOF02", "GLOW", "NEWPLAY", "REDTEAM", "BLUETEAM",
          "CHATBAR", "SYNCH00", "BLOCKED", "REDFLAG", "BLUEFLAG", "TALY00", "FREEZE"]


def read_goals(img) -> dict:
    sw, jmp = img.read(GOAL_SWITCH, 9), img.read(GOAL_JUMP, 7)
    if sw[:6] != bytes.fromhex("a13aa40d0048") or sw[6:9] != bytes.fromhex("8945e8") or jmp[:3] != bytes.fromhex("2effa0"):
        raise ValueError("goal line switch not where expected in this GAME.EXE")
    count = img.read(GOAL_SWITCH + 9, 4)
    if count[:3] != bytes.fromhex("837de8"):
        raise ValueError("goal line switch not where expected in this GAME.EXE")
    table = struct.unpack_from("<I", jmp, 3)[0]
    out = {}
    for k in range(count[3] + 1):
        at = struct.unpack("<I", img.read(table + 4 * k, 4))[0]
        lines = []
        while True:
            op = img.read(at, 10)
            if op[0] != 0xA1 or op[5] != 0xE8:
                break
            lines.append(_ptr_text(img, struct.unpack_from("<I", op, 1)[0]))
            at += 10
        out[str(k + 1)] = lines
    return out


def read_multi(game_dir: Path) -> dict:
    from .monsters import _exe
    img = _exe(Path(game_dir))
    probe = _ptr_text(img, STRINGS[SENTINEL[0]][1])
    if len(probe) != len(SENTINEL[1]) or not probe.startswith("Choose"):
        raise ValueError("multiplayer strings not where expected in this GAME.EXE")
    tables = {}
    for name, (t, n, tips) in TABLES.items():
        tables[name] = {"addr": hex(t), "tooltips": hex(tips), "buttons": decode_table(img, t, n, tips)}
    strings = {}
    for k, (kind, a) in STRINGS.items():
        strings[k] = {"addr": hex(a), "text": _ptr_text(img, a) if kind == "ptr" else _text(img, a)}
    return {"tables": tables, "strings": strings, "status_keys": STATUS_KEYS, "images": IMAGES, "goals": read_goals(img)}


def sha256_files(paths: list[Path]) -> str:
    """The map's content hash: SHA-256 over each file's bytes in order (the .glb, then the .json); the port's
    map_catalogue.gd computes the same."""
    h = hashlib.sha256()
    for p in paths:
        h.update(Path(p).read_bytes())
    return h.hexdigest()


def maps_manifest(game_dir: Path, levels_dir: Path) -> list[dict]:
    """One entry per LEVELS.TXT row, in file order (the row index is the original's 0x16C27C / 11-byte block [2])."""
    path = Path(game_dir) / "GAMEDATA" / "LEVELS.TXT"
    out = []
    if not path.is_file():
        return out
    row = 0
    for line in path.read_text("latin-1").splitlines():
        cols = line.split()
        if len(cols) < 12:
            continue
        stem = cols[0].upper().removesuffix(".BS6")
        glb, js = Path(levels_dir) / f"{stem}.glb", Path(levels_dir) / f"{stem}.json"
        present = glb.is_file() and js.is_file()
        out.append({
            "id": f"orig:{row}", "row": row, "file": stem, "code": cols[1], "mode": cols[3],
            "letter": cols[3][:1].upper(), "title": " ".join(cols[11:]), "play": play_number(cols[0], cols[3]),
            "source": "original", "present": present,
            "lighting": level_lighting(cols),   # the row's own fog, haze, ambient (Cf1 has two rows)
            "hash": sha256_files([glb, js]) if present else "",
        })
        row += 1
    return out


def play_number(file_name: str, mode: str) -> int:
    """0x344D5: N rows play the digit of lN.bs6 with 2 and 3 swapped and 7 -> 8 (l8 stays 8); D and C rows play 4."""
    if mode[:1].upper() != "N":
        return 4
    stem = file_name.lower().removesuffix(".bs6")
    digits = "".join(c for c in stem if c.isdigit())
    n = int(digits) if digits else 1
    return {2: 3, 3: 2, 7: 8}.get(n, n)


def export_multi(game_dir: Path, out: Path, levels_dir: Path | None = None) -> dict:
    """out/multi.json + out/ui/ art (multi_images.json); levels_dir/maps.json when levels_dir is given."""
    from .bsa import BsaArchive
    from .sprites import _export_images
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    data = read_multi(Path(game_dir))
    (out / "multi.json").write_text(json.dumps(data, indent=1))
    bsi = BsaArchive.open(Path(game_dir) / "GAMEDATA" / "BSI.BSA")
    images = _export_images(bsi, IMAGES, out / "ui", "multi_images.json")
    maps = []
    if levels_dir is not None:
        maps = maps_manifest(Path(game_dir), Path(levels_dir))
        (Path(levels_dir) / "maps.json").write_text(json.dumps({"format": "bs-maps", "version": 1, "maps": maps}, indent=1))
    return {"multi": data, "images": images, "maps": maps}
