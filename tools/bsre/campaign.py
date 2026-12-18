"""The campaign's play order. GAME.EXE's level number (0xDA43A) is the play
order, not the number in a level's file name: table 0xED550[n] names the file for play number n (two numbers
share the last file), and every per-level table (creatures, talk defaults, LEVELS.TXT row, item materials,
the advance bonus 0xED528) is indexed by the play number. Read from the player's GAME.EXE at conversion."""
from __future__ import annotations

import json
import re
import struct
from pathlib import Path

ORDER_TABLE = 0xED550
BONUS_TABLE = 0xED528
SLOTS = 8
SIGIL = re.compile(r"^sigil([a-z])$", re.IGNORECASE)


def read_order(img) -> dict[int, str]:
    ptrs = struct.unpack(f"<{SLOTS + 1}I", img.read(ORDER_TABLE, 4 * (SLOTS + 1)))
    out = {}
    for n in range(1, SLOTS + 1):
        name = img.read(ptrs[n], 12).split(b"\0")[0].decode("ascii")
        out[n] = name.split(".")[0].upper()
    return out


def play_numbers(order: dict[int, str]) -> dict[str, int]:
    """File name -> play number (the highest one when two share a file: code, 7 becomes 8)."""
    out = {}
    for n in sorted(order):
        out[order[n]] = n
    return out


def sigil_letter(model: str) -> int | None:
    m = SIGIL.match(model or "")
    return ord(m.group(1).lower()) - ord("a") if m else None


_cache: dict = {}


def play_number_for(img, name: str) -> int | None:
    key = id(img)
    if key not in _cache:
        _cache[key] = play_numbers(read_order(img))
    return _cache[key].get(name.upper())


def export_campaign(game_dir: Path, out: Path) -> dict:
    from .monsters import _exe
    img = _exe(Path(game_dir))
    order = read_order(img)
    files = []
    for n in sorted(order):
        if order[n] not in files:
            files.append(order[n])
    bonus = [b for b in struct.unpack("<6i", img.read(BONUS_TABLE, 24))]
    data = {"files": files, "play": play_numbers(order), "bonus": bonus}
    Path(out).mkdir(parents=True, exist_ok=True)
    (Path(out) / "campaign.json").write_text(json.dumps(data))
    return data
