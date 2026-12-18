"""Floor hazard textures: the floors that burn the player (GAME.EXE, code).

At start-up 0x418C2 packs seven texture file names into base-40 texture codes (0x75154, the same packing
as a face's 32-bit texture reference, textures.encode_name) and keeps them at 0x3F7C34. Each frame, after
the landing damage, the player's movement routine calls 0x41817: when the player stands on a floor
(0x16BF48) whose plane's texture code (plane header bytes 2-5, [0x3DADEC] + 2) is in that list (0x1BBE3,
repne scasd over 7 codes), the player takes frame ms x 50 / 1000 fire damage (0x42E2F, element 0).

The names are read from the player's own GAME.EXE (each `mov eax, <string>` in 0x418C2), never shipped.
"""
from __future__ import annotations

import json
import struct
from pathlib import Path

from .textures import encode_name

LOADS = [0x418D5 + 0x14 * k for k in range(7)]   # the seven `mov eax, imm32` (B8) loading each name
MOV_EAX = 0xB8


def _cstring(img, addr: int, limit: int = 16) -> str:
    raw = img.read(addr, limit)
    end = raw.find(b"\0")
    if end < 0:
        raise ValueError("hazard texture name not terminated")
    return raw[:end].decode("ascii", "replace")


def read_hazards(img) -> dict:
    """{"names": [BSI names, upper case], "codes": [32-bit texture codes]} in the code's order."""
    names = []
    for at in LOADS:
        op = img.read(at, 5)
        if op[0] != MOV_EAX:
            raise ValueError("floor hazard loader not where expected in this GAME.EXE")
        s = _cstring(img, struct.unpack_from("<I", op, 1)[0])
        if not s.lower().endswith(".bsi") or not 1 <= len(s) - 4 <= 6:
            raise ValueError(f"unexpected floor hazard texture name {s!r}")
        names.append(s[:-4])
    return {"names": [n.upper() for n in names], "codes": [encode_name(n) for n in names]}


def write_hazards(h: dict, out) -> None:
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "floor_hazards.json").write_text(json.dumps(h, indent=1))


def export_hazards(game_dir, out) -> dict:
    from .le import LeImage
    h = read_hazards(LeImage.open(Path(game_dir) / "GAME.EXE"))
    write_hazards(h, out)
    return h


if __name__ == "__main__":
    import sys
    print(export_hazards(sys.argv[1], sys.argv[2]))
