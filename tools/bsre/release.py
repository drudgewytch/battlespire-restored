"""Release side of the converter: the player's conversion, run by the Windows installer, or by the game's own SETUP
screen where there is no installer (macOS, Linux).

The game ships an embedded Python that runs this module as a child process. stdout carries only JSON, one object
per line (ASCII: other letters are escaped); human text goes to stderr and to --log.

Usage:  python -I -m bsre.release [--out FILE] version
        python -I -m bsre.release detect
        python -I -m bsre.release validate <install>
        python -I -m bsre.release convert <install> <data_dir> [--log FILE] [--force] [--full]
  version   {"version": "0.12.1", "data_version": 1}
  detect    [{"source": "gog"|"steam"|"xbox"|"linux", "path": ..., "valid": true|false}, ...]
  validate  validate()'s dict; exit 0 when "ok" is true, else 1
  convert   (human text goes to --log only when it is given, else to stderr)
            one progress line as each step starts:  {"step": 3, "of": 16, "label": "sprites", "done": 0.31}
            ("done": the share of the work finished before this step), then one result line:
            {"result": "ok", "done": 1.0, "manifest": {...}}  (exit 0), or
            {"result": "error", "step": i, "label": ..., "code": ..., "message": ...}  (exit 1)
            The output is written to <data_dir>.new and swapped in at the end: a failed or cancelled run leaves
            <data_dir> as it was. --force converts an unknown GAME.EXE (developers); --full writes the developer
            profile (refresh.STEPS) instead of the release one.
  unpack    python -I -m bsre.release unpack <GOG's setup_....exe> <folder> [--tool innoextract]
            unpacks GOG's Windows installer into <folder> (macOS, Linux: the game ships innoextract), emptied first;
            {"result": "ok", "root": <the folder with GAME.EXE>} or an error line as convert's
  --out FILE  the JSON lines go to FILE (appended, one open and close per line, so another program can read it
            while the run goes on) instead of stdout; convert then starts with {"pid": <its process id>}, so a parent
            that started it without a handle (the Windows installer) can stop exactly this process.
"""
from __future__ import annotations

import argparse
import contextlib
import datetime
import hashlib
import json
import os
import shutil
import sys
import traceback
from pathlib import Path

VERSION = "0.12.1"     # the game's version string (application/config/version)
DATA_VERSION = 1       # the converted output's shape; game/scripts/data.gd DATA_VERSION must match

CD_IMAGE_SUFFIXES = (".gog", ".iso", ".bin", ".img")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def find_cd_image(root: Path) -> Path | None:
    """The CD image in the install folder (GOG's game.gog, or a .iso / .bin / .img), as cdimage.export_voice finds it."""
    try:
        images = sorted(p for p in root.iterdir() if p.is_file() and p.suffix.lower() in CD_IMAGE_SUFFIXES)
    except OSError:
        return None
    return images[0] if images else None


def write_manifest(build: Path, game_root: Path, sections: dict[str, str]) -> dict:
    """Writes build/manifest.json, the last file of a conversion; the game checks its data_version at start."""
    m = {
        "format": "bs-data",
        "data_version": DATA_VERSION,
        "converter": VERSION,
        "game_exe_sha256": sha256_file(game_root / "GAME.EXE"),
        "cd_image": find_cd_image(game_root) is not None,
        "sections": dict(sections),
        "converted_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    }
    build.mkdir(parents=True, exist_ok=True)
    (build / "manifest.json").write_text(json.dumps(m, indent=1), encoding="utf-8")
    return m


# ---------- validate ----------

# GAME.EXE builds the converter reads tables from (SHA-256 -> name). The Steam and Microsoft Store releases are
# accepted whenever their GAME.EXE matches one of these.
KNOWN_GAME_EXE: dict[str, str] = {
    "a07299044a65d3294450ada6312908c90d26a6b265d13806010dd16527e0ee3e": "v1.5",   # GOG and Steam ship the same GAME.EXE
}

# The data files of the known release. A different hash is a warning only: their readers are structural.
KNOWN_FILES: dict[str, str] = {
    "GAMEDATA/3D.BSA": "ce13abac7be66d45265ee7bf02c238074664e9f278f50086adcba3a3e5a076bd",
    "GAMEDATA/BS6.BSA": "ac74242d339cb471cfd021bea664140747ab9267fd1c2f216bb565862ad2051e",
    "GAMEDATA/BSI.BSA": "fedd605a9a8adbd6f31f60df95c530cde49d257d55bbf66c3a81a10129098121",
    "GAMEDATA/FLC.BSA": "59515fcf2fa9eb2f1414dc1c129bfb0be2e8fcf6627a490abd28fc219432d47d",
    "GAMEDATA/TXT.BSA": "bd821d25f2c31356fe2e34d9f93f0f9c8d591a4bd331d94d80ba5bc5a854d2b6",
    "GAMEDATA/SPIRE.SND": "de20745183172bfb44b83bc349af9654d7758bbe09c186fe3a91a3b6eae26a2b",
}

REQUIRED_FILES = ["GAME.EXE", "GAMEDATA/BSI.BSA", "GAMEDATA/3D.BSA", "GAMEDATA/BS6.BSA", "GAMEDATA/FLC.BSA",
                  "GAMEDATA/TXT.BSA", "GAMEDATA/SPIRE.SND", "GAMEDATA/TEXT.RSC"]

# Messages for the installer's "Your Battlespire" page, by result code.
MESSAGES = {
    "ok": "Found Battlespire ({version}).",
    "not_found": "Battlespire is not in this folder. It needs GAME.EXE and the GAMEDATA folder.",
    "missing_files": "This Battlespire folder is missing some files: {missing}.",
    "needs_patch": "This looks like an original CD install of Battlespire (version 1.0). Battlespire Restored needs "
                   "version 1.5. Apply Bethesda's official Battlespire v1.5 patch to this install, then try again. "
                   "If this copy already has the v1.5 patch, please report its GAME.EXE (SHA-256 {sha}).",
    "unknown_version": "This GAME.EXE is a version Battlespire Restored does not know (SHA-256 {sha}). "
                       "Please report it, with where your copy of the game came from.",
}


def _is_install(p: Path) -> bool:
    return (p / "GAMEDATA").is_dir() and (p / "GAME.EXE").is_file()


def find_root(folder: Path) -> Path | None:
    """The install folder: `folder` itself, or the one folder below it that holds GAME.EXE and GAMEDATA."""
    if _is_install(folder):
        return folder
    try:
        subs = sorted(p for p in folder.iterdir() if p.is_dir())
    except OSError:
        return None
    for p in subs:
        if _is_install(p):
            return p
    return None


def _patched_to_15(root: Path) -> bool:
    """The v1.5 patch leaves patch.txt ("Battlespire v1.5 Patch File Readme") in the install."""
    try:
        for p in root.iterdir():
            if p.is_file() and p.name.lower() == "patch.txt":
                return "v1.5" in p.read_text(encoding="latin-1", errors="replace")[:4096]
    except OSError:
        pass
    return False


def validate(root: Path, known: dict[str, str] = KNOWN_GAME_EXE) -> dict:
    """Checks an install. Only reads. `result` is one of MESSAGES' codes; `message` is the text for the player."""
    root = Path(root)
    r = {"ok": False, "result": "not_found", "message": "", "root": str(root), "version": None,
         "game_exe_sha256": "", "missing": [], "mismatched": [], "cd_image": None, "errors": []}
    real = find_root(root)
    if real is None:
        r["message"] = MESSAGES["not_found"]
        r["errors"].append(r["message"])
        return r
    r["root"] = str(real)
    r["missing"] = [f for f in REQUIRED_FILES if not (real / f).is_file()]
    cd = find_cd_image(real)
    r["cd_image"] = str(cd) if cd else None
    try:
        r["game_exe_sha256"] = sha256_file(real / "GAME.EXE")
    except OSError as e:
        r["errors"].append(f"GAME.EXE could not be read: {e}")
    for rel, want in KNOWN_FILES.items():
        p = real / rel
        if p.is_file():
            try:
                if sha256_file(p) != want:
                    r["mismatched"].append(rel)
            except OSError as e:
                r["errors"].append(f"{rel} could not be read: {e}")
    if r["missing"]:
        r["result"] = "missing_files"
        r["message"] = MESSAGES["missing_files"].format(missing=", ".join(r["missing"]))
    elif r["game_exe_sha256"] in known:
        r["version"] = known[r["game_exe_sha256"]]
        r["result"] = "ok"
        r["message"] = MESSAGES["ok"].format(version=r["version"])
    elif r["game_exe_sha256"] and not _patched_to_15(real):
        r["result"] = "needs_patch"
        r["message"] = MESSAGES["needs_patch"].format(sha=r["game_exe_sha256"])
    else:
        r["result"] = "unknown_version"
        r["message"] = MESSAGES["unknown_version"].format(sha=r["game_exe_sha256"] or "unreadable")
    if r["result"] != "ok":
        r["errors"].insert(0, r["message"])
    r["ok"] = r["result"] == "ok" and not r["errors"]
    return r


# ---------- Steam's text files ----------

def _vdf_tokens(text: str):
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c in "{}":
            yield c
            i += 1
        elif c == '"':
            j, buf = i + 1, []
            while j < n and text[j] != '"':
                if text[j] == "\\" and j + 1 < n:
                    j += 1
                buf.append(text[j])
                j += 1
            yield ("s", "".join(buf))
            i = j + 1
        elif c == "/" and text.startswith("//", i):
            while i < n and text[i] != "\n":
                i += 1
        else:
            i += 1


def parse_vdf(text: str) -> dict:
    """Valve's KeyValues text (libraryfolders.vdf, appmanifest_*.acf) as nested dicts. Malformed input: {}."""
    root: dict = {}
    stack = [root]
    key = None
    try:
        for t in _vdf_tokens(text):
            if t == "{":
                if key is None:
                    return {}
                child: dict = {}
                stack[-1].setdefault(key, child)
                stack.append(child)
                key = None
            elif t == "}":
                if len(stack) == 1:
                    return {}
                stack.pop()
                key = None
            elif key is None:
                key = t[1]
            else:
                stack[-1].setdefault(key, t[1])
                key = None
    except Exception:
        return {}
    return root if len(stack) == 1 else {}


def parse_libraryfolders(text: str) -> list[str]:
    """The library paths in steamapps/libraryfolders.vdf (the 2021 format and the older one)."""
    top = next(iter(parse_vdf(text).values()), {})
    out = []
    if isinstance(top, dict):
        for k, v in top.items():
            if not k.isdigit():
                continue
            p = v.get("path") if isinstance(v, dict) else v
            if isinstance(p, str) and p:
                out.append(p)
    return out


def parse_appmanifest(text: str) -> dict:
    """The AppState block of an appmanifest_<id>.acf (installdir, name, ...)."""
    top = next(iter(parse_vdf(text).values()), {})
    return top if isinstance(top, dict) else {}


# ---------- detect ----------

GOG_GAME_ID = "1435829464"
STEAM_APP_ID = "1812420"


def _gog_registry() -> list[str]:
    if sys.platform != "win32":
        return []
    import winreg
    out = []
    for key in (rf"SOFTWARE\WOW6432Node\GOG.com\Games\{GOG_GAME_ID}", rf"SOFTWARE\GOG.com\Games\{GOG_GAME_ID}"):
        try:
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, key) as k:
                out.append(str(winreg.QueryValueEx(k, "path")[0]))
        except OSError:
            pass
    return out


def _default_steam_roots(home: Path) -> list[Path]:
    if sys.platform == "win32":
        roots = []
        try:
            import winreg
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam") as k:
                roots.append(Path(winreg.QueryValueEx(k, "SteamPath")[0]))
        except OSError:
            pass
        return roots + [Path(r"C:\Program Files (x86)\Steam"), Path(r"C:\Program Files\Steam")]
    if sys.platform == "darwin":
        return [home / "Library/Application Support/Steam"]
    return [home / ".local/share/Steam", home / ".steam/steam",
            home / ".var/app/com.valvesoftware.Steam/.local/share/Steam"]


def _default_fixed(home: Path) -> list[Path]:
    if sys.platform == "win32":
        out = [Path(r"C:\GOG Games\Battlespire"), Path(r"C:\Program Files (x86)\GOG Galaxy\Games\Battlespire"),
               Path(r"C:\Program Files (x86)\GOG.com\Battlespire")]
        try:
            out += sorted(p / "Content" for p in Path(r"C:\XboxGames").glob("*Battlespire*"))
        except OSError:
            pass
        return out
    out = []
    patterns = ["Games/Heroic/*Battlespire*", "Games/*attlespire*", "GOG Games/*Battlespire*",
                "Games/*attlespire*/drive_c/GOG Games/*Battlespire*"]
    if sys.platform == "darwin":   # Windows copies in CrossOver; not Desktop, Documents or Downloads (macOS asks first)
        bottle = "Library/Application Support/CrossOver/Bottles/*/drive_c/"
        patterns += [bottle + "GOG Games/*Battlespire*", bottle + "Program Files (x86)/GOG Galaxy/Games/*Battlespire*",
                     bottle + "Program Files (x86)/Steam/steamapps/common/*Battlespire*"]
    for pattern in patterns:
        try:
            out += sorted(home.glob(pattern))
        except OSError:
            pass
    return out


def _search(folder: Path, depth: int = 2) -> Path | None:
    """The install at `folder` or up to `depth` levels below it (the folder holding GAMEDATA/BSI.BSA)."""
    try:
        if (folder / "GAMEDATA" / "BSI.BSA").is_file():
            return folder
        if depth > 0 and folder.is_dir():
            for p in sorted(q for q in folder.iterdir() if q.is_dir()):
                hit = _search(p, depth - 1)
                if hit:
                    return hit
    except OSError:
        pass
    return None


def _steam_games(steam_roots: list[Path]) -> list[Path]:
    out = []
    for steam in steam_roots:
        libs = [steam]
        try:
            libs += [Path(p) for p in parse_libraryfolders(
                (steam / "steamapps" / "libraryfolders.vdf").read_text(encoding="utf-8", errors="replace"))]
        except OSError:
            pass
        for lib in libs:
            try:
                acf = (lib / "steamapps" / f"appmanifest_{STEAM_APP_ID}.acf").read_text(encoding="utf-8",
                                                                                       errors="replace")
            except OSError:
                continue
            installdir = parse_appmanifest(acf).get("installdir")
            if isinstance(installdir, str) and installdir:
                out.append(lib / "steamapps" / "common" / installdir)
    return out


def _source_of(p: Path) -> str:
    if "xboxgames" in str(p).lower() or "windowsapps" in str(p).lower():
        return "xbox"
    return "gog" if sys.platform == "win32" else "linux"


def detect(home: Path | None = None, steam_roots: list[Path] | None = None,
           gog_registry=None, fixed: list[Path] | None = None, known: dict[str, str] = KNOWN_GAME_EXE) -> list[dict]:
    """Installs found on this machine: [{"source": "gog"|"steam"|"xbox"|"linux", "path", "valid"}], one per folder."""
    home = Path.home() if home is None else Path(home)
    steam_roots = _default_steam_roots(home) if steam_roots is None else steam_roots
    gog_registry = _gog_registry if gog_registry is None else gog_registry
    fixed = _default_fixed(home) if fixed is None else fixed
    candidates: list[tuple[str, Path]] = [("gog", Path(p)) for p in gog_registry()]
    candidates += [("steam", p) for p in _steam_games(steam_roots)]
    candidates += [(_source_of(p), Path(p)) for p in fixed]
    seen, out = set(), []
    for source, folder in candidates:
        game = _search(folder)
        if game is None:
            continue
        key = os.path.normcase(os.path.realpath(game))
        if key in seen:
            continue
        seen.add(key)
        out.append({"source": source, "path": str(game), "valid": validate(game, known)["ok"]})
    return out


# ---------- unpack ----------

UNPACK_MESSAGES = {
    "not_installer": "This isn't a GOG installer for Battlespire. It should be the file GOG calls "
                     "setup_an_elder_scrolls_legend_battlespire....exe.",
    "unpack_failed": "GOG's installer could not be unpacked. It may not have finished downloading: download it again, "
                     "then try once more.",
    "no_tool": "The part that unpacks GOG's installer is missing: download Battlespire Restored again.",
}


def bundled_innoextract() -> Path:
    """innoextract in the release's converter folder: converter/app/bsre/release.py -> converter/innoextract."""
    return Path(__file__).resolve().parents[2] / "innoextract"


def unpack(setup: Path, dest: Path, tool: Path | None = None, emit=print) -> int:
    """GOG's Windows installer into `dest` (a folder of ours, emptied first). Nothing in the installer is run."""
    import subprocess

    def fail(code: str) -> int:
        shutil.rmtree(dest, ignore_errors=True)
        emit({"result": "error", "step": 0, "label": "unpack", "code": code, "message": UNPACK_MESSAGES[code]})
        return 1
    tool, setup, dest = Path(tool or bundled_innoextract()), Path(setup), Path(dest)
    if not tool.is_file():
        return fail("no_tool")
    if dest.exists() and any(p.name not in ("app", "__unpacked__") for p in dest.iterdir()):
        raise ValueError(f"{dest} holds other files")
    shutil.rmtree(dest, ignore_errors=True)
    dest.mkdir(parents=True)
    (dest / "__unpacked__").touch()      # marks the folder as ours
    listing = subprocess.run([str(tool), "--list", "--silent", str(setup)], stdin=subprocess.DEVNULL, capture_output=True)
    if listing.returncode != 0 or b"GAMEDATA" not in listing.stdout.upper():
        print(listing.stderr.decode("utf-8", "replace"))
        return fail("not_installer")
    child = subprocess.Popen([str(tool), "--extract", "--silent", "--exclude-temp", "--output-dir", str(dest), str(setup)],
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    parent = os.getppid()
    while True:
        try:
            _, err = child.communicate(timeout=1.0)
            break
        except subprocess.TimeoutExpired:
            if os.getppid() != parent:       # the game went away
                child.kill()
                return fail("unpack_failed")
    print(err.decode("utf-8", "replace"))
    root = find_root(dest)
    if child.returncode != 0 or root is None:
        return fail("unpack_failed")
    emit({"result": "ok", "root": str(root)})
    return 0


# ---------- convert ----------

# Seconds each release step took on the GOG install (WSL over a Windows drive; 584 s in all): "done" is weighted by
# them so the bar moves evenly. A step not listed counts 1.
STEP_WEIGHTS: dict[str, float] = {
    "extract": 94, "levels": 70, "sprites": 36, "monsters": 1, "items": 10, "talk": 1, "talk_clips": 150,
    "level_data": 1, "text": 2, "spells": 4, "videos": 189, "sounds": 4, "menus": 15, "classes": 1, "automap": 4,
    "multi": 2, "branding": 1,
}

CONVERT_MESSAGES = {
    "inside_install": "The converted data cannot go inside the game's own folder: choose another folder.",
    "folder_not_empty": "That folder already holds other files: choose an empty folder or a new one.",
    "swap_failed": "The converted data could not be moved into place ({error}). Close anything using the folder "
                   "and try again.",
}


OUT_FILE: Path | None = None   # --out: the JSON lines go here instead of stdout


def print_json(obj: dict) -> None:
    line = json.dumps(obj, ensure_ascii=True) + "\n"
    if OUT_FILE is not None:
        with open(OUT_FILE, "a", encoding="ascii", newline="\n") as f:
            f.write(line)
        return
    out = sys.__stdout__ if sys.__stdout__ is not None else sys.stdout
    out.write(line)
    out.flush()


class _Tee:
    """Human text: the log file when there is one (stderr stays quiet, so a parent reading only stdout never
    blocks on a full stderr pipe), else stderr."""

    def __init__(self, log):
        self.log = log

    def write(self, s: str) -> int:
        if self.log is not None:
            self.log.write(s)
            return len(s)
        try:
            sys.stderr.write(s)
        except (UnicodeEncodeError, ValueError, OSError):
            pass
        return len(s)

    def flush(self) -> None:
        if self.log is not None:
            self.log.flush()


def _rmtree(p: Path) -> None:
    if p.exists():
        shutil.rmtree(p)


def _is_converted(p: Path) -> bool:
    return (p / "manifest.json").is_file() or (p / "levels" / "index.json").is_file()


RENAME_TRIES = 10
RENAME_WAIT = 0.5   # seconds, doubled per try up to 4 s: antivirus and indexers hold new files for a moment


def _rename(src: Path, dst: Path) -> None:
    import time
    wait = RENAME_WAIT
    for k in range(RENAME_TRIES):
        try:
            src.rename(dst)
            return
        except PermissionError:
            if k == RENAME_TRIES - 1:
                raise
            time.sleep(wait)
            wait = min(wait * 2, 4.0)


class _Failed(Exception):
    def __init__(self, step: int, label: str, code: str, message: str):
        super().__init__(message)
        self.step, self.label, self.code, self.message = step, label, code, message


def convert(game_root: Path, data_dir: Path, steps=None, emit=print_json, force: bool = False,
            known: dict[str, str] = KNOWN_GAME_EXE, log: Path | None = None) -> int:
    """Converts the install into data_dir through data_dir.new and a swap. Returns 0 on success, else 1.
    Every outcome ends with one result line on `emit`."""
    log_file = None
    stage = {"step": 0, "label": "validate"}
    try:
        if log is not None:
            Path(log).parent.mkdir(parents=True, exist_ok=True)
            log_file = open(log, "w", encoding="utf-8")
        tee = _Tee(log_file)
        with contextlib.redirect_stdout(tee):
            try:
                return _convert(Path(game_root), Path(data_dir), steps, emit, force, known, tee, stage)
            except _Failed as f:
                print(f"ERROR at step {f.step} ({f.label}): {f.message}")
                emit({"result": "error", "step": f.step, "label": f.label, "code": f.code, "message": f.message})
                return 1
    except Exception as exc:
        code = "not_writable" if isinstance(exc, PermissionError) else "internal"
        msg = f"{type(exc).__name__}: {exc}"
        if code == "not_writable":
            msg = "Battlespire Restored cannot write there (" + msg + "). Choose another folder."
        try:
            if log_file is not None:
                traceback.print_exc(file=log_file)
        except Exception:
            pass
        emit({"result": "error", "step": stage["step"], "label": stage["label"], "code": code, "message": msg})
        return 1
    finally:
        if log_file is not None:
            log_file.close()


def _convert(game_root: Path, data_dir: Path, steps, emit, force: bool, known: dict[str, str], tee: _Tee,
             stage: dict) -> int:
    from . import refresh
    steps = refresh.RELEASE_STEPS if steps is None else steps
    if data_dir.name in ("", ".", ".."):
        raise _Failed(0, "validate", "folder_not_empty", CONVERT_MESSAGES["folder_not_empty"])
    new = data_dir.with_name(data_dir.name + ".new")
    old = data_dir.with_name(data_dir.name + ".old")
    print(f"Battlespire Restored converter {VERSION}: {game_root} -> {data_dir}")
    v = validate(game_root, known)
    if not (v["ok"] or (force and v["result"] in ("unknown_version", "needs_patch"))):
        raise _Failed(0, "validate", v["result"], v["message"])
    root = Path(v["root"])
    if root.resolve() == data_dir.resolve() or root.resolve() in data_dir.resolve().parents:
        raise _Failed(0, "validate", "inside_install", CONVERT_MESSAGES["inside_install"])
    if data_dir.exists() and (not data_dir.is_dir() or (any(data_dir.iterdir()) and not _is_converted(data_dir))):
        raise _Failed(0, "validate", "folder_not_empty", CONVERT_MESSAGES["folder_not_empty"])
    _rmtree(new)                                     # a crashed or cancelled run's leftovers
    new.mkdir(parents=True)
    n = len(steps)
    total = sum(STEP_WEIGHTS.get(label, 1.0) for label, _ in steps) or 1.0
    finished = 0.0
    for i, (label, fn) in enumerate(steps, 1):
        stage.update(step=i, label=label)
        emit({"step": i, "of": n, "label": label, "done": round(finished / total, 4)})
        print(f"== step {i}/{n}: {label}")
        try:
            rc = fn(root, new)
            if rc:
                raise RuntimeError(f"step {label} returned {rc}")
        except (Exception, SystemExit) as exc:
            traceback.print_exc(file=tee)
            shutil.rmtree(new, ignore_errors=True)
            raise _Failed(i, label, "step_failed", f"{type(exc).__name__}: {exc}")
        finished += STEP_WEIGHTS.get(label, 1.0)
    stage.update(step=n, label="manifest")
    sections = {label: "ok" for label, _ in steps}
    if v["cd_image"] is None:
        for label in ("videos", "talk_clips"):
            if label in sections:
                sections[label] = "no_cd_image"   # videos and voices need the CD image
    manifest = write_manifest(new, root, sections)
    stage.update(step=n, label="swap")
    try:
        _rmtree(old)
        if data_dir.exists():
            _rename(data_dir, old)
        try:
            _rename(new, data_dir)
        except OSError:
            if old.exists() and not data_dir.exists():
                _rename(old, data_dir)
            raise
    except OSError as exc:
        shutil.rmtree(new, ignore_errors=True)
        raise _Failed(n, "swap", "swap_failed", CONVERT_MESSAGES["swap_failed"].format(error=exc))
    shutil.rmtree(old, ignore_errors=True)   # the swap is done; a locked leftover is not an error
    print(f"done: {data_dir}")
    emit({"result": "ok", "done": 1.0, "manifest": manifest})
    return 0


def _test_steps():
    """--steps-for-test: two quick steps that write marker files (the CLI test)."""
    def step(name):
        def fn(root: Path, build: Path) -> None:
            print(f"human text from {name}")
            (build / f"{name}.txt").write_text(name)
        return fn
    return [("one", step("one")), ("two", step("two"))]


_JOB = None   # the job object's handle: held until this process ends


def _end_workers_with_me() -> None:
    """Windows: put this process in a job that ends every process in it when its last handle closes (this one's,
    when it exits or is ended). The worker processes some steps start (the videos) join it, so ending the converter
    by its PID (the installer's Cancel) ends them too. Best effort: nothing changes where it can't be done."""
    global _JOB
    if os.name != "nt" or _JOB is not None:
        return
    try:
        import ctypes
        from ctypes import wintypes

        class Basic(ctypes.Structure):
            _fields_ = [("PerProcessUserTimeLimit", ctypes.c_int64), ("PerJobUserTimeLimit", ctypes.c_int64),
                        ("LimitFlags", wintypes.DWORD), ("MinimumWorkingSetSize", ctypes.c_size_t),
                        ("MaximumWorkingSetSize", ctypes.c_size_t), ("ActiveProcessLimit", wintypes.DWORD),
                        ("Affinity", ctypes.c_size_t), ("PriorityClass", wintypes.DWORD),
                        ("SchedulingClass", wintypes.DWORD)]

        class Extended(ctypes.Structure):
            _fields_ = [("Basic", Basic), ("Io", ctypes.c_uint64 * 6), ("ProcessMemoryLimit", ctypes.c_size_t),
                        ("JobMemoryLimit", ctypes.c_size_t), ("PeakProcessMemoryUsed", ctypes.c_size_t),
                        ("PeakJobMemoryUsed", ctypes.c_size_t)]

        k32 = ctypes.WinDLL("kernel32", use_last_error=True)
        k32.CreateJobObjectW.restype = wintypes.HANDLE
        k32.GetCurrentProcess.restype = wintypes.HANDLE
        job = k32.CreateJobObjectW(None, None)
        if not job:
            return
        info = Extended()
        info.Basic.LimitFlags = 0x2000   # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        if not k32.SetInformationJobObject(wintypes.HANDLE(job), 9, ctypes.byref(info), ctypes.sizeof(info)):
            return
        if k32.AssignProcessToJobObject(wintypes.HANDLE(job), wintypes.HANDLE(k32.GetCurrentProcess())):
            _JOB = job
    except (OSError, AttributeError, ValueError):
        pass


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="python -m bsre.release", description=__doc__.split("\n")[0])
    ap.add_argument("--out", help="write the JSON lines to this file instead of stdout")
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("version")
    sub.add_parser("detect")
    va = sub.add_parser("validate")
    va.add_argument("install")
    co = sub.add_parser("convert")
    co.add_argument("install")
    co.add_argument("data_dir")
    co.add_argument("--log")
    co.add_argument("--force", action="store_true", help="convert an unknown GAME.EXE (developers)")
    co.add_argument("--full", action="store_true", help="the developer profile (refresh.STEPS)")
    co.add_argument("--steps-for-test", action="store_true", help=argparse.SUPPRESS)
    un = sub.add_parser("unpack")
    un.add_argument("setup")
    un.add_argument("dest")
    un.add_argument("--tool", default="")
    ic = sub.add_parser("icon", help="give the installed exes the converted gold icon (data_dir/branding/icon.ico)")
    ic.add_argument("data_dir")
    ic.add_argument("exe", nargs="+")
    ic.add_argument("--install", default="", help="the Battlespire folder, to make the icon when the data lacks it")
    ic.add_argument("--location", default="", help="the game's data_location.cfg (its install), the same fallback")
    a = ap.parse_args(argv)
    global OUT_FILE
    OUT_FILE = Path(a.out) if a.out else None
    if OUT_FILE is not None and a.cmd == "convert":
        print_json({"pid": os.getpid()})
    if a.cmd == "convert":
        _end_workers_with_me()
    if a.cmd == "version":
        print_json({"version": VERSION, "data_version": DATA_VERSION})
        return 0
    if a.cmd == "detect":
        print_json(detect())   # type: ignore[arg-type]
        return 0
    if a.cmd == "validate":
        r = validate(Path(a.install))
        print_json(r)
        return 0 if r["ok"] else 1
    if a.cmd == "unpack":
        with contextlib.redirect_stdout(sys.stderr):
            return unpack(Path(a.setup), Path(a.dest), Path(a.tool) if a.tool else None, emit=print_json)
    if a.cmd == "icon":
        from .branding import location_install, make_icon, set_exe_icon
        ico = Path(a.data_dir) / "branding" / "icon.ico"
        if not ico.is_file():   # data converted before the icon was part of it: make just the icon
            for root in (a.install, location_install(Path(a.location)) if a.location else ""):
                if root and Path(root).is_dir() and make_icon(Path(root), ico.parent):
                    break
        done = {e: set_exe_icon(Path(e), ico) for e in a.exe}
        print_json({"icon": str(ico), "set": done})
        return 0 if all(done.values()) else 1
    from . import refresh
    steps = _test_steps() if a.steps_for_test else (refresh.STEPS if a.full else refresh.RELEASE_STEPS)
    return convert(Path(a.install), Path(a.data_dir), steps=steps, force=a.force,
                   log=Path(a.log) if a.log else None)


if __name__ == "__main__":
    sys.exit(main())
