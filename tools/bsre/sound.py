"""Sound effects (GAMEDATA/SPIRE.SND), the GAME.EXE tables that pick them, and the CD music.
Nothing from the game is stored in the repo: this runs on the player's install.

SPIRE.SND is a numbered BSA (type 0x200, 370 records on the GOG release). Each record is a complete RIFF WAVE
(PCM, 8-bit unsigned, mono). 9 records carry a wrong RIFF size field: the archive index size is the truth, so
every WAV is rewritten with a clean header.

Trigger tables (code; addresses for the GOG GAME.EXE, sanity-checked on read):
  SWING         u16 x15 by weapon type: the player's swing sound; 0xFFFF = none (ranged weapons)  (0x49567)
  HIT_WEAPON    u16 x16 by the player's weapon type (15 = bare hands, which reads on into the next table) (0x43E0C)
  HIT_CREATURE  u16 x16 by the attacking creature's type (0x43E0C)
  MISS_FLAG     u16 x16 by the target's creature type: 0 -> MISS_IDS list 0, else list 1 (0x43E6A reads
                word [0xEF23C + 2 x type]; the code says 0xEF23C)
  MISS_IDS      u32 x3 then u32 x9 (0xEF1B6, 0xEF1C2)
  MONSTER_SETS  u32 x4 per creature type x16: idle, attack, hurt, death (0x48749)
  AMBIENT       u32 x32: a random one plays at a path node (0x1CDA5)
  FOOTSTEPS     u32 x10: two per player (alternating feet), player 0 first (0x417C3)
"""
from __future__ import annotations

import json
import shutil
import struct
from pathlib import Path

from .bsa import BsaArchive

SWING = 0xEF840
HIT_WEAPON = 0xEF1FE
HIT_CREATURE = 0xEF21C
MISS_FLAG = 0xEF23C
MISS_IDS = 0xEF1B6
MONSTER_SETS = 0xEF25F
AMBIENT = 0xED334
FOOTSTEPS = 0xEECE0
MAX_ID = 507   # highest id in SPIRE.SND (data)


def _clean_wav(rec: bytes) -> tuple[bytes, dict]:
    """Parse one record's fmt and data chunks (bounded by the record), and rebuild a canonical WAV."""
    if rec[:4] != b"RIFF" or rec[8:12] != b"WAVE":
        raise ValueError("record is not a RIFF WAVE")
    pos, fmt, data = 12, None, None
    while pos + 8 <= len(rec):
        cid = rec[pos:pos + 4]
        size = struct.unpack_from("<I", rec, pos + 4)[0]
        body = rec[pos + 8:pos + 8 + size]
        if cid == b"fmt ":
            fmt = body[:16]
        elif cid == b"data":
            data = body
            break
        pos += 8 + size + (size & 1)
    if fmt is None or data is None:
        raise ValueError("WAV without fmt or data")
    tag, ch, rate, _br, align, bits = struct.unpack("<HHIIHH", fmt)
    pad = b"\x00" if len(data) & 1 else b""   # RIFF chunks are padded to an even size
    body = b"WAVE" + b"fmt " + struct.pack("<I", 16) + fmt + b"data" + struct.pack("<I", len(data)) + data + pad
    frames = len(data) // max(align, 1)
    return b"RIFF" + struct.pack("<I", len(body)) + body, {"rate": rate, "bits": bits, "channels": ch,
                                                          "frames": frames, "seconds": frames / rate}


def read_snd(raw: bytes) -> dict[int, dict]:
    """id -> {wav (clean bytes), rate, bits, channels, frames, seconds}."""
    arc = BsaArchive(raw, "SPIRE.SND")
    out = {}
    for e in arc.entries:
        wav, info = _clean_wav(arc.read(e))
        info["wav"] = wav
        out[e.record_id] = info
    return out


def export_sounds(game_dir, out) -> int:
    """build/sounds/<id>.wav + sounds.json {id: {rate, frames, ms}}. Returns the number of sounds."""
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    snd = read_snd((Path(game_dir) / "GAMEDATA" / "SPIRE.SND").read_bytes())
    meta = {}
    for sid in sorted(snd):
        s = snd[sid]
        (out / f"{sid}.wav").write_bytes(s["wav"])
        meta[str(sid)] = {"rate": s["rate"], "frames": s["frames"], "ms": s["seconds"] * 1000.0}
    (out / "sounds.json").write_text(json.dumps(meta, indent=0))
    return len(snd)


def _ids(img, addr: int, n: int, fmt: str) -> list:
    size = struct.calcsize(fmt)
    return [struct.unpack(fmt, img.read(addr + size * k, size))[0] for k in range(n)]


def read_trigger_tables(img) -> dict:
    swing = [None if v == 0xFFFF else v for v in _ids(img, SWING, 15, "<H")]
    miss_a = _ids(img, MISS_IDS, 3, "<I")
    t = {
        "swing": swing,
        "hit_weapon": _ids(img, HIT_WEAPON, 16, "<H"),
        "hit_creature": _ids(img, HIT_CREATURE, 16, "<H"),
        "miss_flag": _ids(img, MISS_FLAG, 16, "<H"),
        "miss_ids": [miss_a, _ids(img, MISS_IDS + 12, 9, "<I")],
        "monster_sets": [_ids(img, MONSTER_SETS + 16 * k, 4, "<I") for k in range(16)],
        "ambient": _ids(img, AMBIENT, 32, "<I"),
        "footsteps": _ids(img, FOOTSTEPS, 10, "<I"),
    }
    ids = [v for v in swing if v is not None] + t["hit_weapon"] + t["hit_creature"] + t["miss_ids"][0] + \
        t["miss_ids"][1] + [v for s in t["monster_sets"] for v in s] + t["ambient"] + t["footsteps"]
    if not all(1 <= v <= MAX_ID for v in ids) or not all(f in (0, 1) for f in t["miss_flag"]):
        raise ValueError("sound tables not where expected in this GAME.EXE")
    return t


def export_triggers(game_dir, out) -> None:
    from .le import LeImage
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    t = read_trigger_tables(LeImage.open(Path(game_dir) / "GAME.EXE"))
    (out / "triggers.json").write_text(json.dumps(t, indent=1))


def export_music(game_dir, out) -> int:
    """Copy the install's CD audio rips (MUSIC/TrackNN.ogg) to `out`. Returns how many were copied."""
    src = Path(game_dir) / "MUSIC"
    if not src.is_dir():
        return 0
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    n = 0
    for f in sorted(src.iterdir()):
        if f.suffix.lower() == ".ogg" and f.stem.lower().startswith("track"):
            dst = out / f"Track{int(f.stem[5:]):02d}.ogg"
            if not dst.exists() or dst.stat().st_size != f.stat().st_size:
                shutil.copyfile(f, dst)
            n += 1
    return n


def export_all(game_dir, build) -> None:
    build = Path(build)
    n = export_sounds(game_dir, build / "sounds")
    export_triggers(game_dir, build / "sounds")
    m = export_music(game_dir, build / "music")
    print(f"   {n} sounds, {m} music tracks")


if __name__ == "__main__":
    import sys
    export_all(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else Path(__file__).resolve().parents[2] / "build")
