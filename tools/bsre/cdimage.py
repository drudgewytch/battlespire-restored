"""Read files from the game's CD image (the GOG install's game.gog: raw 2352-byte sectors, or a plain
2048-byte ISO). Only ISO 9660 directories and files are needed: the voice archive WAVES.BSA is only on the CD."""
from __future__ import annotations

import struct
from pathlib import Path

SECTOR = 2048


class CdImage:
    def __init__(self, path: str | Path):
        self.path = Path(path)
        self._f = open(self.path, "rb")
        self.raw, self.header = self._layout()
        pvd = self._sector(16)
        if pvd[1:6] != b"CD001":
            raise ValueError(f"{path}: no ISO 9660 volume")
        self.root = self._record(pvd, 156)

    def _layout(self) -> tuple[bool, int]:
        for raw, header in ((False, 0), (True, 16), (True, 24)):
            stride = 2352 if raw else SECTOR
            self._f.seek(16 * stride + header)
            if self._f.read(6)[1:6] == b"CD001":
                return raw, header
        raise ValueError(f"{self.path}: not a CD image")

    def _sector(self, lba: int, count: int = 1) -> bytes:
        if not self.raw:
            self._f.seek(lba * SECTOR)
            return self._f.read(SECTOR * count)
        out = bytearray()
        for i in range(count):
            self._f.seek((lba + i) * 2352 + self.header)
            out += self._f.read(SECTOR)
        return bytes(out)

    @staticmethod
    def _record(buf: bytes, o: int) -> dict:
        n = buf[o + 32]
        return {"lba": struct.unpack_from("<I", buf, o + 2)[0], "size": struct.unpack_from("<I", buf, o + 10)[0],
                "dir": bool(buf[o + 25] & 2), "name": buf[o + 33:o + 33 + n].decode("latin-1").split(";")[0]}

    def _list(self, rec: dict) -> list[dict]:
        buf = self._sector(rec["lba"], (rec["size"] + SECTOR - 1) // SECTOR)
        out, o = [], 0
        while o < len(buf):
            ln = buf[o]
            if ln == 0:                      # records don't cross sectors: go to the next one
                o = (o // SECTOR + 1) * SECTOR
                continue
            r = self._record(buf, o)
            if r["name"] not in ("\0", "\1"):
                out.append(r)
            o += ln
        return out

    def find(self, name: str) -> str | None:
        """The path of the first file named `name` (any case), searching the whole disc."""
        stack = [("", self.root)]
        while stack:
            prefix, rec = stack.pop()
            for r in self._list(rec):
                path = f"{prefix}/{r['name']}"
                if r["dir"]:
                    stack.append((path, r))
                elif r["name"].upper() == name.upper():
                    return path
        return None

    def _resolve(self, path: str) -> dict:
        rec = self.root
        for part in [p for p in path.split("/") if p]:
            rec = next(r for r in self._list(rec) if r["name"].upper() == part.upper())
        return rec

    def list(self, path: str) -> list[str]:
        """File names in directory `path` (StopIteration if it does not exist)."""
        return [r["name"] for r in self._list(self._resolve(path)) if not r["dir"]]

    def read(self, path: str) -> bytes:
        rec = self._resolve(path)
        return self._sector(rec["lba"], (rec["size"] + SECTOR - 1) // SECTOR)[:rec["size"]]


def export_voice(game_dir: Path, out: Path) -> list[str]:
    """Every WAV in the CD image's WAVES.BSA into out/ (none if the install has no CD image)."""
    import json
    from .bsa import BsaArchive
    game_dir, out = Path(game_dir), Path(out)
    images = [p for p in game_dir.iterdir() if p.suffix.lower() in (".gog", ".iso", ".bin", ".img")]
    names: list[str] = []
    for img in images:
        try:
            cd = CdImage(img)
        except ValueError:
            continue
        path = cd.find("WAVES.BSA")
        if not path:
            continue
        arc = BsaArchive(cd.read(path), path)
        out.mkdir(parents=True, exist_ok=True)
        for e in arc.entries:
            (out / e.name.upper()).write_bytes(arc.read(e))
            names.append(e.name.upper())
        break
    out.mkdir(parents=True, exist_ok=True)
    (out / "voice.json").write_text(json.dumps(sorted(names)))
    return names
