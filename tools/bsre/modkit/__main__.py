"""The modkit's command line.

  python -m bsre.modkit compile MAP [--out DIR] [--build DIR] [--user-dir DIR] [--force]
        a TrenchBroom .map -> a mod map folder (manifest.json, <FILE>.glb, <FILE>.json); default --out: the game's
        user folder (--user-dir, else found) mods/maps/<map name>, else a folder next to the map
  python -m bsre.modkit setup [--build DIR] [--out DIR] [--game-exe PATH] [--python PATH] [--user-dir DIR] [--json]
        the TrenchBroom game folder and texture set, written from the player's converted data
  python -m bsre.modkit pack FOLDER --game INSTALL [--build DIR] [--zip PATH] [--json]
        release_scan's fingerprint check over a mod before sharing; a zip only when it is clean
  python -m bsre.modkit check-download FOLDER --game INSTALL --build DIR [--json]
        a map downloaded from a network game's host: the pack scan against the install, its PNGs against the
        converted textures; exit 0 = ok
  --json (setup, pack, check-download; the game): stdout is one JSON result line, the human text goes to stderr
  python -m bsre.modkit check-textures FOLDER [--build DIR]
        mod texture PNGs: is each a converted name, and how many pixels are off its palette
"""
from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

from .compile import compile_map, safe_stem

REPO = Path(__file__).resolve().parents[3]
DEFAULT_BUILD = REPO / "build"
APP_FOLDERS = ("Battlespire Restored", "BattlespireRemastered", os.path.join("Godot", "app_userdata", "Battlespire Rebuild"))


def appdata() -> Path | None:
    if os.environ.get("APPDATA"):
        return Path(os.environ["APPDATA"])
    users = Path("/mnt/c/Users")   # WSL: the Windows user's roaming folder
    user = os.environ.get("USER", "")
    for cand in ([users / user] if user else []) + (sorted(users.iterdir()) if users.is_dir() else []):
        p = cand / "AppData" / "Roaming"
        if p.is_dir():
            return p
    return None


def user_dir() -> Path | None:
    """(see the code)"""
    if os.environ.get("BS_USER_DIR"):
        return Path(os.environ["BS_USER_DIR"])
    root = appdata()
    if root is None:
        return None
    for f in APP_FOLDERS:
        if (root / f).is_dir():
            return root / f
    return None


def default_out(map_path: Path, user: Path | None = None) -> Path:
    u = user if user is not None else user_dir()
    name = safe_stem(map_path.stem).lower()
    return u / "mods" / "maps" / name if u else map_path.parent / name


def cmd_compile(a) -> int:
    out = Path(a.out) if a.out else default_out(Path(a.map), Path(a.user_dir) if a.user_dir else None)
    build = Path(a.build) if a.build else (DEFAULT_BUILD if DEFAULT_BUILD.is_dir() else None)
    r = compile_map(Path(a.map), out, build, a.force)
    for w in r.warnings:
        print("warning:", w)
    for e in r.errors:
        print("error:", e)
    if r.out_dir is None:
        print(f"FAILED: {len(r.errors)} error(s); nothing written (fix them or use --force)")
        return 1
    print(f"wrote {r.out_dir} ({len(r.meta['objects'])} objects, {len(r.meta['flats'])} markers, "
          f"{len(r.meta['lights'])} lights)")
    return 1 if r.errors else 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="python -m bsre.modkit", description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("compile")
    c.add_argument("map")
    c.add_argument("--out")
    c.add_argument("--build")
    c.add_argument("--force", action="store_true")
    c.add_argument("--user-dir", help="the game's user folder (TrenchBroom's compile profile from the game's setup)")
    from . import pack, setup
    setup.add_parser(sub)
    pack.add_parsers(sub)
    a = ap.parse_args(argv)
    fn = {"compile": cmd_compile, "setup": setup.run, "pack": pack.run_pack,
          "check-textures": pack.run_check_textures, "check-download": pack.run_check_download}[a.cmd]
    if not getattr(a, "json", False):
        return fn(a)
    return _run_json(fn, a)


def _run_json(fn, a) -> int:
    """--json: the command's human text to stderr, then its report (a.report) as one ASCII JSON line on stdout."""
    import contextlib
    import json
    import traceback
    rc = 1
    a.report = {}
    try:
        with contextlib.redirect_stdout(sys.stderr):
            rc = fn(a)
    except Exception as exc:   # the game shows the message; the trace goes to stderr
        traceback.print_exc()
        a.report = {"result": "error", "message": f"{type(exc).__name__}: {exc}"}
        rc = 1
    report = a.report or {"result": "ok" if rc == 0 else "error", "message": ""}
    sys.stdout.write(json.dumps(report, ensure_ascii=True) + "\n")
    sys.stdout.flush()
    return rc


if __name__ == "__main__":
    sys.exit(main())
