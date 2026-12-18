"""pack: every file of the mod folder goes through tools/release_scan.py's fingerprint scan against the player's
install (and, with --build, the converted output: a converted texture copied into a mod is caught there). Any copied
run of 63+ bytes refuses the pack; a clean folder is zipped. check-download: a map received from a network game's
host (map download), checked on the joiner's machine before anything is loaded: the pack scan against the joiner's
own install, its .glb / .json against the joiner's converted levels (a copied converted original level), and each
PNG's 8 x 8 tiles against the converted textures (release_scan.art_tile_scan). Result {"result": "ok"} or {"result":
"refused", "code": "game_bytes" | "game_art", "detail": ...}. check-textures: each PNG named after a converted
texture is compared with that texture's palette (its light row 31, the colours the original shading draws at full
light); pixels off the palette are counted.
"""
from __future__ import annotations

import re
import sys
import zipfile
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[2]


def _scan_module():
    if str(TOOLS) not in sys.path:
        sys.path.insert(0, str(TOOLS))
    import release_scan
    return release_scan


def scan_folder(folder: Path, game: Path, build: Path | None = None) -> list:
    """release_scan findings (game-bytes) for every file under `folder`."""
    rs = _scan_module()
    files = [(p.relative_to(folder).as_posix(), p.read_bytes()) for p in sorted(Path(folder).rglob("*")) if p.is_file()]
    findings = rs.fingerprint_scan(rs.install_files(Path(game)), files, Path(game))
    if build is not None:
        findings += rs.fingerprint_scan(rs.converted_files(Path(build)), files, Path(build))
    return findings


LEVEL_TYPES = {".glb", ".json"}
LEVEL_DISTINCT = 4   # fingerprint_scan's `distinct`: blocks common to many places are skipped (seconds, not minutes)
LEVEL_RUN = 16 << 10   # a run this long from a converted level is a copy (legitimate maps share at most a few KB)
LEVEL_SHARE = 0.5      # or runs covering half a file


def converted_levels(build: Path) -> list[Path]:
    """The converted original levels (the converted data's levels folder, .glb and .json; not its textures)."""
    levels = Path(build) / "levels"
    if not levels.is_dir():
        return []
    return sorted(p for p in levels.iterdir() if p.is_file() and p.suffix.lower() in LEVEL_TYPES)


def scan_converted_levels(folder: Path, build: Path) -> list:
    """A downloaded map's .glb / .json against the joiner's converted levels: a converted original level copied into
    a "mod" map holds none of the install's raw bytes, so the install scan alone passes it. Only the levels folder:
    the whole converted tree takes far too long to scan on a join.

    Unlike the install scan, a short shared run is no proof here: our own exporter writes the same glTF JSON, brush
    faces on the same grid share their UVs, and a placed prop is the converted model's own mesh (Bloodpit shares runs
    of up to 4.4 KB with the converted levels). A copy is refused: one run of LEVEL_RUN bytes or more (the smallest
    converted level is about 19 KB), or runs covering LEVEL_SHARE of a file. One error finding, or none."""
    rs = _scan_module()
    files = [(p.relative_to(folder).as_posix(), p.read_bytes()) for p in sorted(Path(folder).rglob("*"))
             if p.is_file() and p.suffix.lower() in LEVEL_TYPES and p.name.lower() != "manifest.json"]
    sources = converted_levels(build)
    if not files or not sources:
        return []
    found = rs.fingerprint_scan(sources, files, Path(build), distinct=LEVEL_DISTINCT)
    sizes = dict((name, len(data)) for name, data in files)
    longest: dict[str, tuple[int, object]] = {}
    total: dict[str, int] = {}
    for f in found:
        m = re.match(r"(\d+) bytes", f.detail)
        n = int(m.group(1)) if m else 0
        total[f.path] = total.get(f.path, 0) + n
        if n > longest.get(f.path, (0, None))[0]:
            longest[f.path] = (n, f)
    for path, (n, f) in sorted(longest.items()):
        if n >= LEVEL_RUN or total[path] >= LEVEL_SHARE * sizes.get(path, 1):
            return [rs.Finding("error", "game-bytes", path, f"{f.detail} (a converted level's; {total[path]} of "
                               f"{sizes.get(path, 0)} bytes shared)")]
    return []


def pack(folder: Path, game: Path | None, build: Path | None, zip_path: Path | None) -> tuple[int, list[str]]:
    folder = Path(folder)
    if game is None or not Path(game).is_dir():
        return 1, ["pack needs your Battlespire install (--game or BATTLESPIRE_DIR) to check the mod against"]
    if not folder.is_dir():
        return 1, [f"no folder {folder}"]
    findings = scan_folder(folder, Path(game), build)
    lines = [str(f) for f in findings]
    if any(f.severity == "error" for f in findings):
        return 1, lines + ["REFUSED: the mod holds bytes copied from the game; share names, not game files"]
    zp = Path(zip_path) if zip_path else folder.parent / f"{folder.name}.zip"
    with zipfile.ZipFile(zp, "w", zipfile.ZIP_DEFLATED) as z:
        for p in sorted(folder.rglob("*")):
            if p.is_file():
                z.write(p, Path(folder.name) / p.relative_to(folder))
    return 0, lines + [f"clean: wrote {zp}"]


def check_download(folder: Path, game: Path | None, build: Path | None) -> dict:
    folder = Path(folder)
    if game is None or not Path(game).is_dir():
        return {"result": "error", "code": "no_install", "message": "no Battlespire install to check the map against"}
    if not folder.is_dir():
        return {"result": "error", "code": "no_folder", "message": f"no folder {folder}"}
    bad = [f for f in scan_folder(folder, Path(game)) if f.severity == "error"]
    if not bad and build is not None:
        bad = [f for f in scan_converted_levels(folder, Path(build)) if f.severity == "error"]
    if bad:
        return {"result": "refused", "code": "game_bytes", "detail": str(bad[0])}
    pngs = sorted(p for p in folder.rglob("*") if p.is_file() and p.suffix.lower() == ".png")
    if pngs:
        tex = Path(build) / "levels" / "textures" if build is not None else None
        if tex is None or not tex.is_dir():
            return {"result": "error", "code": "no_build", "message": "no converted textures to check the map's against"}
        rs = _scan_module()
        art = rs.art_tile_scan(pngs, sorted(tex.glob("*.png")))
        if art:
            return {"result": "refused", "code": "game_art", "detail": str(art[0])}
    return {"result": "ok"}


def check_textures(folder: Path, build: Path) -> list[dict]:
    from PIL import Image
    out = []
    for p in sorted(Path(folder).rglob("*.png")):
        name = p.stem.upper()
        lut = Path(build) / "levels" / "textures" / f"{name}.lut.png"
        im = Image.open(p).convert("RGBA")
        row = {"file": str(p), "name": name, "size": im.size, "converted": lut.is_file(), "off_palette": 0}
        if lut.is_file():
            lim = Image.open(lut).convert("RGB")
            pal = {lim.getpixel((k, lim.height - 1)) for k in range(lim.width)}
            px = [im.getpixel((x, y)) for y in range(im.height) for x in range(im.width)]
            px = [c for c in px if c[3] > 0]
            row["off_palette"] = sum(1 for c in px if c[:3] not in pal)
            row["pixels"] = len(px)
        out.append(row)
    return out


def add_parsers(sub) -> None:
    import os
    p = sub.add_parser("pack")
    p.add_argument("folder")
    p.add_argument("--game", default=os.environ.get("BATTLESPIRE_DIR"))
    p.add_argument("--build")
    p.add_argument("--zip")
    p.add_argument("--json", action="store_true", help="stdout: one JSON result line (the game's map tools)")
    d = sub.add_parser("check-download")
    d.add_argument("folder")
    d.add_argument("--game", default=os.environ.get("BATTLESPIRE_DIR"))
    d.add_argument("--build")
    d.add_argument("--json", action="store_true", help="stdout: one JSON result line (the game's map download)")
    c = sub.add_parser("check-textures")
    c.add_argument("folder")
    c.add_argument("--build")


def run_pack(a) -> int:
    rc, lines = pack(Path(a.folder), Path(a.game) if a.game else None, Path(a.build) if a.build else None,
                     Path(a.zip) if a.zip else None)
    print("\n".join(lines))
    if rc == 0:
        a.report = {"result": "ok", "zip": lines[-1].removeprefix("clean: wrote "), "notes": lines[:-1]}
    elif lines and lines[-1].startswith("REFUSED"):
        a.report = {"result": "refused", "message": "Not packed: the map holds bytes copied from the game. Share "
                    "names, not game files.", "findings": lines[:-1]}
    else:
        a.report = {"result": "error", "message": lines[0] if lines else "pack failed"}
    return rc


def run_check_download(a) -> int:
    a.report = check_download(Path(a.folder), Path(a.game) if a.game else None, Path(a.build) if a.build else None)
    print(a.report.get("detail", a.report.get("message", "")) or "clean")
    return 0 if a.report["result"] == "ok" else 1


def run_check_textures(a) -> int:
    from .__main__ import DEFAULT_BUILD
    rows = check_textures(Path(a.folder), Path(a.build) if a.build else DEFAULT_BUILD)
    bad = 0
    for r in rows:
        if not r["converted"]:
            print(f"{r['name']}: a new name, drawn without the original light shading")
        elif r["off_palette"]:
            bad += 1
            print(f"{r['name']}: {r['off_palette']} of {r['pixels']} pixels are off the texture's palette "
                  "(the game uses the nearest palette colour)")
        else:
            print(f"{r['name']}: ok")
    return 1 if bad else 0
