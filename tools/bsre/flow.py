"""Level-flow names and lines read from the player's own GAME.EXE; never
shipped.

- Play 2's exit floor: level start 0x2661F packs a texture name (`mov eax, <name>` at 0x26615, 0x75154) into
  [0x16BF3C]; the hook (0x3E78E) compares the floor plane's texture code with it.
- Play 3's exit floor: the hook packs another name (`mov eax, <name>` at 0x3E96A) and compares it the same way.
- The global talk flag 0x59A7F reads (`mov eax, <name>` at 0x59A8D): the melee special (0x42710) and the beam
  object's rule (0x4AC6F) test it.
- The beam object's message line: the text pointer at 0xE82CD (0x4AC78).
- The line shown when a player's blow is zeroed by the play 5 weapon rule: the text pointer at 0xE8481 (0x42D73).
- The final videos (0x130B1): `mov eax, <name>` at 0x130E2 (female, [0x1703B6] set) and 0x130EE (male).
- The item panel's texture count per play (level setup 0x2648F-0x2666E): `mov dword [0x16BF24], n` at 0x26528
  (play 1) and 0x2658E (play 2); the panel is done after n - 1 uses (0x3E4C7 / 0x3E448 set [0x16FFB8] at the last
  texture).
- The item panel's textures (same setup): n `mov eax, <name>` loads 0x14 bytes apart from 0x264B5 (play 1) and
  0x265B1 (play 2) fill the table 0x1016E4. Each use (0x3E4C7) puts the next one on the panel object's face (the
  first face with the current one), and a load puts entry [player +0x25E] there (0x26577 / 0x26669 -> 0x3E448).
  Only the first is on a level face, so export_flow also writes the others' textures (write_panel_textures).
- Play 5's temple door refusal (0x4D42A): the text pointer at 0xE82C1 (0x4D4A8).
- The three critical-hit lines (0x42C2E-0x42CE6): the text pointers at 0xE8475, 0xE8479, 0xE847D.
- The fumble's stumble line (0x42AF1, the roll under 50 that starts the 2000 ms ready delay): the pointer at 0xE82C5.
"""
from __future__ import annotations

import json
import struct
from pathlib import Path

from .textures import encode_name

MOV_EAX = 0xB8
EXIT_LOADS = {"2": 0x26615, "3": 0x3E96A}
FLAG_LOAD = 0x59A8D
BEAM_MESSAGE = 0xE82CD
ZERO_MESSAGE = 0xE8481
VIDEO_LOADS = {"F": 0x130E2, "M": 0x130EE}
PANEL_COUNT_STORES = {"1": 0x26528, "2": 0x2658E}
PANEL_COUNT_OPCODE = bytes.fromhex("c70524bf1600")   # mov dword ptr [0x16BF24], imm32
PANEL_TEXTURE_LOADS = {"1": 0x264B5, "2": 0x265B1}   # the first `mov eax, <name>` of each play's texture table
PANEL_TEXTURE_STRIDE = 0x14                          # mov edx, -1 / mov eax, name / call 0x75154 / mov [table+4k], eax
CRIT_MESSAGES = (0xE8475, 0xE8479, 0xE847D)
TEMPLE_MESSAGE = 0xE82C1   # play 5's temple door refused (any count but six): 0x4D4A8 -> 0x1D211
STUMBLE_MESSAGE = 0xE82C5  # the fumble's stumble: 0x42AF1 -> 0x1D211
POTION_NAMES = {40: 0xE8679, 39: 0xE867D}  # the inventory label's two fixed potion names (0x4F7B3), "... (%d)"
# The counter panels' message lines, read where the per-level hook (0x3E578) loads them (`mov eax, [ptr]` = A1 ptr):
# play 3 (the gate doors refused, a panel item placed, the third one: the gate opened), play 6 (a key placed, the
# third: the gate opened, no key carried: the reminder).
PANEL_LINES = {"3": {"blocked": 0x3E825, "placed": 0x3E925, "opened": 0x3E912},
               "6": {"placed": 0x3EAE0, "opened": 0x3EB10, "needed": 0x3EB1C}}
SCREENSHOT_ERROR = 0x1E2DC   # the screenshot file couldn't be created (0x1E2D6): `mov eax, [ptr]`
# The gamma keys (0x1DF12): Ctrl + "=" adds 1 to [0xEC024] up to a cap (cmp at 0x1DF4E), Ctrl + "-" adds a step
# (fadd at 0x1DFC1) down to 0; the line shows 1 + value * scale (fmul at 0x1DF6A) with the format at 0x1DF7A.
GAMMA_FORMAT = 0x1DF7A
GAMMA_CAP = 0x1DF4E          # cmp dword ptr [0xEC024], imm32 (a float's bits)
GAMMA_SCALE = 0x1DF6A        # fmul qword ptr [addr]
GAMMA_DOWN = 0x1DFC1         # fadd qword ptr [addr]


def _cstring(img, addr: int, limit: int = 160) -> str:
    raw = img.read(addr, limit)
    end = raw.find(b"\0")
    if end < 0:
        raise ValueError("string not terminated")
    return raw[:end].decode("latin-1")


def _loaded(img, at: int) -> str:
    op = img.read(at, 5)
    if op[0] != MOV_EAX:
        raise ValueError(f"level-flow loader at {at:#x} not where expected in this GAME.EXE")
    return _cstring(img, struct.unpack_from("<I", op, 1)[0])


def _texture(img, at: int) -> dict:
    s = _loaded(img, at)
    if not s.lower().endswith(".bsi") or not 1 <= len(s) - 4 <= 6:
        raise ValueError(f"unexpected exit texture name {s!r}")
    return {"name": s[:-4].upper(), "code": encode_name(s[:-4])}


def _video(img, at: int) -> str:
    s = _loaded(img, at)
    if not s.lower().endswith(".smk"):
        raise ValueError(f"unexpected video name {s!r}")
    return s[:-4].upper()


def _panel_count(img, at: int) -> int:
    op = img.read(at, 10)
    if op[:6] != PANEL_COUNT_OPCODE:
        raise ValueError(f"panel count store at {at:#x} not where expected in this GAME.EXE")
    n = struct.unpack_from("<I", op, 6)[0]
    if not 2 <= n <= 6:   # the texture table 0x1016E4 has six slots
        raise ValueError(f"unexpected panel count {n}")
    return n


def _panel_textures(img, play: str, count: int) -> list[str]:
    out = []
    for i in range(count):
        s = _loaded(img, PANEL_TEXTURE_LOADS[play] + PANEL_TEXTURE_STRIDE * i)
        if not s.lower().endswith(".bsi") or not 1 <= len(s) - 4 <= 6:
            raise ValueError(f"unexpected panel texture name {s!r}")
        out.append(s[:-4].upper())
    return out


def _text(img, ptr_at: int) -> str:
    return _cstring(img, struct.unpack_from("<I", img.read(ptr_at, 4))[0])


def _code_text(img, at: int) -> str:
    """The string a `mov eax, [ptr]` (A1 ptr) at `at` loads."""
    op = img.read(at, 5)
    if op[0] != 0xA1:
        raise ValueError(f"message load at {at:#x} not where expected in this GAME.EXE")
    return _text(img, struct.unpack_from("<I", op, 1)[0])


def _gamma(img) -> dict:
    cap, scale, down = img.read(GAMMA_CAP, 10), img.read(GAMMA_SCALE, 6), img.read(GAMMA_DOWN, 6)
    if cap[:2] != b"\x81\x3d" or scale[:2] != b"\xdc\x0d" or down[:2] != b"\xdc\x05":
        raise ValueError("gamma key code not where expected in this GAME.EXE")
    fmt = _loaded(img, GAMMA_FORMAT)
    if fmt.count("%") != 1 or "%0.1f" not in fmt:
        raise ValueError(f"unexpected gamma format {fmt!r}")
    return {"format": fmt, "max": struct.unpack_from("<f", cap, 6)[0], "min": 0.0, "step": 1.0,
            "down": struct.unpack("<d", img.read(struct.unpack_from("<I", down, 2)[0], 8))[0],
            "scale": struct.unpack("<d", img.read(struct.unpack_from("<I", scale, 2)[0], 8))[0]}


def read_flow(img) -> dict:
    flag = _loaded(img, FLAG_LOAD)
    if not 1 <= len(flag) <= 32:
        raise ValueError("unexpected talk flag name")
    counts = {k: _panel_count(img, a) for k, a in PANEL_COUNT_STORES.items()}
    return {"exit_textures": {k: _texture(img, a) for k, a in EXIT_LOADS.items()},
            "armor_flag": flag,
            "beam_message": _cstring(img, struct.unpack_from("<I", img.read(BEAM_MESSAGE, 4))[0]),
            "zero_message": _text(img, ZERO_MESSAGE),
            "final_videos": {k: _video(img, a) for k, a in VIDEO_LOADS.items()},
            "panel_counts": counts,
            "panel_textures": {k: _panel_textures(img, k, n) for k, n in counts.items()},
            "crit_messages": [_text(img, a) for a in CRIT_MESSAGES],
            "temple_message": _text(img, TEMPLE_MESSAGE),
            "stumble_message": _text(img, STUMBLE_MESSAGE),
            "potion_names": {str(k): _text(img, a) for k, a in POTION_NAMES.items()},
            "panel_lines": {p: {k: _code_text(img, a) for k, a in d.items()} for p, d in PANEL_LINES.items()},
            "screenshot_error": _code_text(img, SCREENSHOT_ERROR),
            "gamma": _gamma(img)}


def write_flow(d: dict, out) -> None:
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "level_flow.json").write_text(json.dumps(d, indent=1))


def write_panel_textures(panel_textures: dict, out, write) -> None:
    """Every play's panel textures into out/textures (`write(name, dir)` writes one, as the level export does)."""
    for play in sorted(panel_textures):
        for name in panel_textures[play]:
            write(name, Path(out) / "textures")


def export_flow(game_dir, out) -> dict:
    from .bsa import BsaArchive
    from .le import LeImage
    from .textures import TextureCache, TextureRef
    d = read_flow(LeImage.open(Path(game_dir) / "GAME.EXE"))
    write_flow(d, out)
    archive = BsaArchive.open(Path(game_dir) / "GAMEDATA" / "BSI.BSA")
    caches = {}

    def one(name: str, tex_dir: Path) -> None:
        cache = caches.setdefault(tex_dir, TextureCache(archive, tex_dir))
        if cache.png_for(TextureRef(name, 0, False)) is None:
            raise ValueError(f"panel texture {name} not in BSI.BSA")
    write_panel_textures(d["panel_textures"], out, one)
    return d
