"""Captions (subtitles) for the intro video, read from the player's own GAME.EXE.

The original draws them in its Smacker loop (0x1EB53): when the `captions` key of SPIRE.CFG is on ([0x170C24],
asked by the installer: "Enable captions?") and the file is story.smk, it calls 0x1E897 with the frame number
every frame. That function is a chain of frame thresholds (code constants) picking a string pointer from the
table at 0xE8A65 (16 slots); text strings live in the data object. Only STORY has captions.

Drawing (0x1EB11): a box of colour 0 at (120, 440) 400 x 22 on the 640 x 480 screen, then the line in the current
font (font 1, white, set at start-up by 0x10430) centred on x 320 (width as 0x13A81: glyph w + 1, blank 5) with
its top at y 445. A threshold that sets the pointer to 0 draws the empty box for that frame; frames in a gap
draw nothing.

Output build/videos/captions.json: {"STORY": {"font", "box", "centre_x", "text_y", "lines": [[start, end, text]]}}
with frames half-open [start, end); an empty text is the bare box.
"""
from __future__ import annotations

import json
import re
import struct
from pathlib import Path

FONT = 1
BOX = [120, 440, 400, 22]
CENTRE_X = 320
TEXT_Y = 445

# mov [ebp-0x20], eax; mov dword [ebp-0x1c], 0; mov dword [ebp-0x18], imm32 (the first frame)
_PROLOGUE = re.compile(rb"\x89\x45\xe0\xc7\x45\xe4\x00\x00\x00\x00\xc7\x45\xe8(....)", re.S)
# mov eax, [ebp-0x18]; add eax, imm8 | imm32; cmp eax, [ebp-0x20]
_STEP = re.compile(rb"\x8b\x45\xe8(?:\x83\xc0(.)|\x05(....))\x3b\x45\xe0", re.S)
_SET_TEXT = re.compile(rb"\x7e.\xa1(....)", re.S)                       # jle next; mov eax, [ptr]
_SET_BLANK = re.compile(rb"\x7e.\xc7\x45\xe4\x00\x00\x00\x00", re.S)      # jle next; mov [ebp-0x1c], 0
_GAP = re.compile(rb"\x0f\x8f....|\x7f.", re.S)                          # jg return (near or short)


def parse_caption_code(code: bytes) -> tuple[int, list[tuple[int, int, int | None]]]:
    """The caption chain at the start of `code`: (first frame, [(start, end, pointer address or None)]).
    None is the bare box; gaps (nothing drawn) are left out."""
    m = _PROLOGUE.match(code, 0) or _PROLOGUE.search(code[:64])
    if not m:
        raise ValueError("no caption prologue")
    base = struct.unpack("<i", m.group(1))[0]
    pos, prev, out = m.end(), base, []
    while True:
        s = _STEP.search(code, pos, pos + 32)
        if not s:
            break
        t = base + (struct.unpack("<b", s.group(1))[0] if s.group(1) is not None
                    else struct.unpack("<i", s.group(2))[0])
        pos = s.end()
        if (x := _SET_TEXT.match(code, pos)):
            out.append((prev, t, struct.unpack("<I", x.group(1))[0]))
            pos = x.end()
        elif (x := _SET_BLANK.match(code, pos)):
            out.append((prev, t, None))
            pos = x.end()
        elif (x := _GAP.match(code, pos)):
            pos = x.end()
        else:
            break
        prev = t
    if not out:
        raise ValueError("no caption thresholds")
    return base, out


def find_caption_code(img) -> int:
    """Address of the caption function (0x1E897 in the GOG GAME.EXE)."""
    for o in img.objects:
        if not o.flags & 0x0004:
            continue
        for m in _PROLOGUE.finditer(o.data):
            start = o.data.rfind(b"\x55\x89\xe5", max(m.start() - 32, 0), m.start())   # push ebp; mov ebp, esp
            try:
                _, lines = parse_caption_code(o.data[m.start():m.start() + 0x400])
            except ValueError:
                continue
            if sum(1 for ln in lines if ln[2] is not None) >= 4:
                return o.base + (start if start >= 0 else m.start())
    raise ValueError("caption function not found")


def _cstr(img, slot: int) -> str:
    """The string a table slot points at (code loads the pointer: mov eax, [slot])."""
    addr = struct.unpack("<I", img.read(slot, 4))[0]
    return img.read(addr, 256).split(b"\0")[0].decode("latin-1")


def story_captions(img) -> dict:
    addr = find_caption_code(img)
    _, lines = parse_caption_code(img.read(addr, 0x400))
    return {"source": f"GAME.EXE 0x{addr:X}", "font": FONT, "box": BOX, "centre_x": CENTRE_X, "text_y": TEXT_Y,
            "lines": [[a, b, _cstr(img, p) if p is not None else ""] for a, b, p in lines]}


def export_captions(game_dir: Path, out: Path) -> dict:
    from .le import LeImage
    data = {"STORY": story_captions(LeImage.open(Path(game_dir) / "GAME.EXE"))}
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "captions.json").write_text(json.dumps(data))
    return data
