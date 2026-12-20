"""Build a release of Battlespire Restored: the Windows installer.

  python tools/package_release.py --platform windows --godot <Godot 4.7.2 console exe> \\
      --python-dir <embedded Python with Pillow and numpy> --game <a Battlespire install> [--iscc <ISCC.exe>] \\
      (--private-terms <list> [--private-allow <lines>] | --no-private-terms)

Steps: export the game with Godot headless (--export-release "Windows Desktop", tests left out by the preset),
check the export holds no test scripts, assemble the release folder (the export, the embedded Python, the
converter's sources, README, notices), sign the executables when a certificate is configured, scan the folder with
tools/release_scan.py against the install (no game bytes may ship), and only on PASS write
BattlespireRestored-Setup-<version>.exe with Inno Setup. There is no portable zip: the game never converts the
player's Battlespire itself, the installer does, so the installer is the only way in.

This script never downloads anything. tools/package/fetch_tools.py fetches and verifies the build tools (Godot's
export templates, the embedded Python and its wheels, Inno Setup); README.md "Packaging" has the steps.

Signing (optional, skipped when nothing is configured): BSRE_SIGNTOOL (signtool.exe, default "signtool"), and
BSRE_SIGN_PFX (+ BSRE_SIGN_PASSWORD) or BSRE_SIGN_THUMBPRINT (a certificate in the user's store), and
BSRE_SIGN_TIMESTAMP (an RFC 3161 timestamp server URL).
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform as _platform
import re
import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
TOOLS = REPO / "tools"
GAME = REPO / "game"
PRODUCT = "BattlespireRestored"
PRESETS = {"windows": "Windows Desktop"}
LEGAL = ("Battlespire Restored is an unofficial fan project. It needs your own copy of An Elder Scrolls Legend: "
         "Battlespire (GOG or Steam) and contains no data from it. Not affiliated with or endorsed by Bethesda "
         "Softworks or ZeniMax Media. The Elder Scrolls and Battlespire are trademarks of ZeniMax Media Inc.")
TEST_SCRIPT_RE = re.compile(rb"scripts/(?:app_tests|tests_[A-Za-z0-9_]+|test_files)\.gd")
IS_WSL = sys.platform == "linux" and "microsoft" in _platform.uname().release.lower()


def win(p: Path | str) -> str:
    """A path as a Windows program wants it (the build runs on Windows, or in WSL calling Windows programs)."""
    if IS_WSL:
        return subprocess.run(["wslpath", "-w", str(p)], check=True, capture_output=True, text=True).stdout.strip()
    return str(p)


def project_version(project_godot: Path) -> str:
    """The one version string: application/config/version in project.godot."""
    section = ""
    for line in project_godot.read_text(encoding="utf-8").splitlines():
        if line.startswith("["):
            section = line.strip()
        elif section == "[application]" and line.startswith("config/version="):
            return line.split("=", 1)[1].strip().strip('"')
    raise SystemExit(f"no application/config/version in {project_godot}")


VERIFIED = "VERIFIED.json"


def _python_files(d: Path) -> dict[str, str]:
    return {f.relative_to(d).as_posix(): hashlib.sha256(f.read_bytes()).hexdigest() for f in sorted(d.rglob("*"))
            if f.is_file() and f.name != VERIFIED and "__pycache__" not in f.parts and f.suffix != ".pyc"}


def write_verified_manifest(python_dir: Path) -> Path:
    """The SHA-256 of every file of an embedded Python made from verified downloads (fetch_tools.py writes it)."""
    m = python_dir / VERIFIED
    m.write_text(json.dumps(_python_files(python_dir), indent=1, sort_keys=True), encoding="utf-8")
    return m


def check_verified_manifest(python_dir: Path) -> list[str]:
    """Problems: files changed, missing or added since fetch_tools.py verified and wrote the folder."""
    m = python_dir / VERIFIED
    if not m.is_file():
        return [f"{python_dir} has no {VERIFIED}: make it with tools/package/fetch_tools.py python"]
    want = json.loads(m.read_text(encoding="utf-8"))
    have = _python_files(python_dir)
    out = [f"changed: {k}" for k in sorted(want) if k in have and have[k] != want[k]]
    out += [f"missing: {k}" for k in sorted(set(want) - set(have))]
    out += [f"added: {k}" for k in sorted(set(have) - set(want))]
    return out


def converter_version() -> str:
    """bsre.release.VERSION, which the converter writes into every manifest: it must be the game's version."""
    m = re.search(r'^VERSION = "([^"]+)"', (TOOLS / "bsre" / "release.py").read_text(encoding="utf-8"), re.M)
    return m.group(1) if m else ""


# ---------- the release folder ----------

def _copy_python(src: Path, dest: Path) -> None:
    shutil.copytree(src, dest, ignore=shutil.ignore_patterns("__pycache__", "*.pyc", VERIFIED))
    pths = sorted(dest.glob("python3*._pth"))
    if not pths:
        raise SystemExit(f"{src} is not an embedded Python (no python3*._pth)")
    zips = sorted(dest.glob("python3*.zip"))
    pths[0].write_text("\n".join([zips[0].name if zips else "python312.zip", ".", "Lib\\site-packages",
                                  "..\\app", ""]), encoding="ascii")


def _copy_converter(app: Path) -> None:
    shutil.copytree(TOOLS / "bsre", app / "bsre",
                    ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
    # the map tools' files beside bsre (TrenchBroom templates, example maps, release_scan.py for the packer's
    # "no game data" check): bsre.modkit.package_files() is the one list
    if str(TOOLS) not in sys.path:
        sys.path.insert(0, str(TOOLS))
    from bsre.modkit import package_files
    for rel in package_files(TOOLS):
        (app / rel).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(TOOLS / rel, app / rel)


def _licence_files(python_dir: Path, site: Path | None = None, python_licence: Path | None = None) -> list[tuple[str, Path]]:
    out = []
    python_licence = python_licence or python_dir / "LICENSE.txt"
    if python_licence.is_file():
        out.append(("CPython (embedded)", python_licence))
    site = site or python_dir / "Lib" / "site-packages"
    for info in sorted(site.glob("*.dist-info")) if site.is_dir() else []:
        name = info.name[: -len(".dist-info")]
        for f in sorted(info.rglob("*")):
            if f.is_file() and re.match(r"(LICEN[CS]E|COPYING|NOTICE)", f.name, re.I):
                out.append((f"{name} ({f.relative_to(info).as_posix()})", f))
    return out


def notices_text(python_dir: Path, engine_notices: str, *, site: Path | None = None, python_licence: Path | None = None,
                 base: str = "THIRD-PARTY-NOTICES.txt") -> str:
    """`site`, `python_licence`: where they are when not as in the Windows embedded Python (package_mac.py)."""
    parts = [(TOOLS / "release" / base).read_text(encoding="utf-8")]
    for title, f in _licence_files(python_dir, site, python_licence):
        parts.append(f"\n\n{'=' * 78}\n{title}\n{'=' * 78}\n\n" + f.read_text(encoding="utf-8", errors="replace"))
    if engine_notices:
        parts.append(f"\n\n{'=' * 78}\nGodot Engine and its third-party components\n{'=' * 78}\n\n" + engine_notices)
    return "".join(parts)


def assemble(out: Path, *, game_export: Path, python_dir: Path, version: str, platform: str,
             engine_notices: str = "") -> Path:
    """The release folder out/BattlespireRestored-<version>-<platform>-x86_64 (replaced if it exists)."""
    folder = out / f"{PRODUCT}-{version}-{platform}-x86_64"
    if folder.exists():
        shutil.rmtree(folder)
    folder.mkdir(parents=True)
    for f in sorted(game_export.iterdir()):
        if f.is_file():
            shutil.copyfile(f, folder / f.name)
    _copy_python(python_dir, folder / "converter" / "python")
    _copy_converter(folder / "converter" / "app")
    readme = (TOOLS / "release" / "README.txt").read_text(encoding="utf-8").replace("{version}", version)
    (folder / "README.txt").write_text(readme.replace("\n", "\r\n"), encoding="utf-8", newline="")
    guide = (TOOLS / "package" / "MAKING-MAPS.md").read_text(encoding="utf-8")
    (folder / "MAKING-MAPS.txt").write_text(guide.replace("\n", "\r\n"), encoding="utf-8", newline="")
    (folder / "THIRD-PARTY-NOTICES.txt").write_text(notices_text(python_dir, engine_notices), encoding="utf-8")
    for lic in ("LICENSE", "LICENSE.txt", "LICENSE.md"):
        if (REPO / lic).is_file():
            shutil.copyfile(REPO / lic, folder / "LICENSE.txt")
            break
    return folder


def pck_test_scripts(pck: Path) -> list[str]:
    """Test scripts named inside an exported pack (the preset's exclude_filter should leave none)."""
    return sorted({m.decode() for m in TEST_SCRIPT_RE.findall(pck.read_bytes())})


# ---------- scan, signing, installer ----------

NOT_SOURCE = {".git", ".godot", "__pycache__", "build", ".pytest_cache"}     # never published


def scan_source(repo: Path, private: list[str]) -> bool:
    """The source tree holds none of the private terms (`private`: release_scan's --private-* arguments). Most of it
    ships compressed inside the .pck, where the package scan can't read it."""
    sys.path.insert(0, str(TOOLS))
    import release_scan
    terms = release_scan.read_lines(Path(private[private.index("--private-terms") + 1]))
    if not terms:
        raise SystemExit("the --private-terms file holds no terms")
    allow = release_scan.read_lines(Path(private[private.index("--private-allow") + 1])) if "--private-allow" in private else []
    files = []
    for d, dirs, names in os.walk(repo):
        dirs[:] = sorted(x for x in dirs if x not in NOT_SOURCE)
        files += [((Path(d) / n).relative_to(repo).as_posix(), (Path(d) / n).read_bytes()) for n in sorted(names)]
    found = release_scan.private_scan(files, terms, allow)
    for f in found:
        print(f)
    print(f"private terms in the source: {'FAIL' if found else 'PASS'} ({len(files)} files, {len(terms)} terms)")
    return not found


def scan(folder: Path, game: Path | None, upstream: list[Path] | None = None, private: list[str] | None = None) -> bool:
    """release_scan over the folder against the install. `upstream`: the verified files the package ships as they
    came (the embedded Python, the engine templates, the licence texts): identical files are not fingerprinted and
    runs they share with the install are warnings."""
    sys.path.insert(0, str(TOOLS))
    import release_scan
    extra = ["--upstream", *[str(u) for u in upstream]] if upstream else []
    against = ["--game", str(game)] if game else []
    if not game:
        os.environ.pop("BATTLESPIRE_DIR", None)
        print("original game data: NOT COMPARED (--no-game-check)")
    return release_scan.main(["--paths", str(folder), *against, *extra, *(private or [])]) == 0


def sign_command(files: list[Path], env: dict) -> list[str]:
    tool = env.get("BSRE_SIGNTOOL", "signtool")
    cmd = [tool, "sign", "/fd", "SHA256"]
    if env.get("BSRE_SIGN_PFX"):
        cmd += ["/f", env["BSRE_SIGN_PFX"]]
        if env.get("BSRE_SIGN_PASSWORD"):
            cmd += ["/p", env["BSRE_SIGN_PASSWORD"]]
    elif env.get("BSRE_SIGN_THUMBPRINT"):
        cmd += ["/sha1", env["BSRE_SIGN_THUMBPRINT"]]
    else:
        return []
    if env.get("BSRE_SIGN_TIMESTAMP"):
        cmd += ["/tr", env["BSRE_SIGN_TIMESTAMP"], "/td", "SHA256"]
    return cmd + [win(f) for f in files]


def sign(files: list[Path], env: dict | None = None) -> list[Path]:
    """Sign with signtool when a certificate is configured; otherwise nothing (returns the files signed)."""
    cmd = sign_command(files, dict(os.environ) if env is None else env)
    if not cmd:
        return []
    subprocess.run(cmd, check=True)
    return list(files)


def converter_data_version() -> int:
    """bsre.release.DATA_VERSION: the installer converts again when the data already there is older."""
    m = re.search(r"^DATA_VERSION = (\d+)", (TOOLS / "bsre" / "release.py").read_text(encoding="utf-8"), re.M)
    if not m:
        raise SystemExit("no DATA_VERSION in tools/bsre/release.py")
    return int(m.group(1))


def installer_command(iscc: Path, folder: Path, version: str, out: Path) -> list[str]:
    return [str(iscc), "/Q", f"/DAppVersion={version}", f"/DDataVersion={converter_data_version()}",
            f"/DSourceDir={win(folder)}", f"/DOutputDir={win(out)}", win(TOOLS / "package" / "installer.iss")]


def appdata() -> Path:
    if IS_WSL:
        v = subprocess.run(["cmd.exe", "/c", "echo %APPDATA%"], capture_output=True, text=True, cwd="/mnt/c").stdout
        return Path(subprocess.run(["wslpath", v.strip()], capture_output=True, text=True).stdout.strip())
    return Path(os.environ["APPDATA"])


def find_iscc() -> Path | None:
    """ISCC.exe of a per-user (or machine-wide) Inno Setup 6."""
    cands = []
    if IS_WSL:
        local = subprocess.run(["cmd.exe", "/c", "echo %LOCALAPPDATA%"], capture_output=True, text=True,
                               cwd="/mnt/c").stdout.strip()
        if local:
            cands.append(Path(subprocess.run(["wslpath", local], capture_output=True, text=True).stdout.strip()))
        cands += [Path("/mnt/c/Program Files (x86)"), Path("/mnt/c/Program Files")]
    else:
        cands += [Path(os.environ.get("LOCALAPPDATA", "")) / "Programs", Path(os.environ.get("ProgramFiles(x86)", "")),
                  Path(os.environ.get("ProgramFiles", ""))]
    for c in cands:
        for sub in ("Inno Setup 6", "Programs/Inno Setup 6"):
            if (c / sub / "ISCC.exe").is_file():
                return c / sub / "ISCC.exe"
    return None


def package(out: Path, *, game_export: Path, python_dir: Path, version: str, platform: str, game: Path | None,
            iscc: Path | None, engine_notices: str = "", upstream: list[Path] | None = None,
            converter_check: bool = False, private: list[str] | None = None) -> int:
    """Assemble, sign, scan; build the installer only when the scan passes. 0 on success. `upstream`: the
    engine's pristine export templates (the embedded Python and the licence texts are added here)."""
    problems = check_verified_manifest(python_dir)
    if problems:
        print("the embedded Python is not the verified one:\n  " + "\n  ".join(problems[:20]))
        return 1
    out.mkdir(parents=True, exist_ok=True)
    for old in (out / f"{PRODUCT}-{version}-{platform}-x86_64.zip", out / f"{PRODUCT}-Setup-{version}.exe"):
        old.unlink(missing_ok=True)       # a failed run must not leave an earlier run's installer (or old zip) behind
    notes = out / "upstream-engine-notices.txt"
    notes.write_text(engine_notices, encoding="utf-8")
    folder = assemble(out, game_export=game_export, python_dir=python_dir, version=version, platform=platform,
                      engine_notices=engine_notices)
    signed = sign(sorted(folder.glob("*.exe")))
    print("signed: " + (", ".join(f.name for f in signed) if signed else "nothing (no certificate configured)"))
    if not scan(folder, game, [python_dir, notes, *(upstream or [])], private):
        print(f"release scan FAILED: {folder} is kept for inspection; no installer written")
        return 1
    if converter_check and not check_converter(folder, game):
        print("the packaged converter failed: no installer written")
        return 1
    if iscc is not None:
        subprocess.run(installer_command(iscc, folder, version, out), check=True, cwd=str(out))
        setup = out / f"{PRODUCT}-Setup-{version}.exe"
        sign([setup])
        print(f"installer: {setup} ({setup.stat().st_size / 1e6:.1f} MB)")
    return 0


# ---------- export and checks with Godot / the embedded Python ----------

def export_game(godot: Path, preset: str, dest: Path) -> Path:
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True)
    exe = dest / f"{PRODUCT}.exe"
    r = subprocess.run([str(godot), "--headless", "--path", win(GAME), "--export-release", preset, win(exe)],
                       stdin=subprocess.DEVNULL, capture_output=True, encoding="utf-8", errors="replace", timeout=1800)
    if r.returncode != 0 or not exe.is_file():
        print(r.stdout[-4000:], r.stderr[-4000:])
        raise SystemExit(f"export failed (exit {r.returncode}); are the 4.7.2 export templates installed?")
    return dest


def engine_notices(godot: Path) -> str:
    r = subprocess.run([str(godot), "--headless", "--script", win(TOOLS / "package" / "godot_notices.gd")],
                       stdin=subprocess.DEVNULL, capture_output=True, encoding="utf-8", errors="replace", timeout=300)
    text = r.stdout.replace("\r\n", "\n")
    if "BEGIN-NOTICES\n" not in text or "\nEND-NOTICES" not in text:
        raise SystemExit("could not read the engine's licence texts")
    return text.split("BEGIN-NOTICES\n", 1)[1].split("\nEND-NOTICES", 1)[0] + "\n"


def check_converter(folder: Path, game: Path | None) -> bool:
    """The packaged converter runs on its own Python: `bsre.release validate` on the install."""
    if not (folder / "converter" / "app" / "bsre" / "release.py").is_file():
        print("converter check skipped: bsre.release is not in this tree")
        return True
    py = folder / "converter" / "python" / "python.exe"
    v = subprocess.run([str(py), "-I", "-B", "-m", "bsre.release", "version"], capture_output=True, text=True,
                       errors="replace", timeout=120, cwd=str(folder))
    print(f"converter version: exit {v.returncode} {v.stdout.strip()[:200]}")
    if v.returncode != 0 or game is None:
        return v.returncode == 0
    r = subprocess.run([str(py), "-I", "-B", "-m", "bsre.release", "validate", win(game)], capture_output=True,
                       text=True, errors="replace", timeout=600, cwd=str(folder))
    print(f"converter validate: exit {r.returncode}\n{r.stdout[-2000:]}{r.stderr[-2000:]}")
    return r.returncode == 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--platform", choices=sorted(PRESETS), default="windows")
    ap.add_argument("--godot", required=True, help="the Godot 4.7.2 console executable")
    ap.add_argument("--python-dir", required=True, help="the embedded Python with Pillow and numpy (fetch_tools.py)")
    what = ap.add_mutually_exclusive_group(required=True)
    what.add_argument("--game", help="a Battlespire install: the package is scanned against it")
    what.add_argument("--no-game-check", action="store_true",
                      help="build without that scan (a build machine has no Battlespire): scan the same source with --game first")
    ap.add_argument("--out", default=str(REPO / "build" / "release"))
    ap.add_argument("--iscc", help="Inno Setup's ISCC.exe (default: look for a per-user or machine install)")
    ap.add_argument("--no-installer", action="store_true", help="the release folder only (no installer)")
    ap.add_argument("--templates", help="Godot's 4.7.2 export templates folder (default: "
                                        "%%APPDATA%%/Godot/export_templates/4.7.2.stable)")
    who = ap.add_mutually_exclusive_group(required=True)
    who.add_argument("--private-terms", help="a file of names, addresses and paths that must not ship, one a line "
                                             "(kept outside the repo): the build stops when the source or the package holds one")
    who.add_argument("--no-private-terms", action="store_true", help="build without that check")
    ap.add_argument("--private-allow", help="a file of whole source lines that may hold a private term")
    a = ap.parse_args(argv)
    private = []
    if a.private_terms:
        private = ["--private-terms", a.private_terms]
        if a.private_allow:
            private += ["--private-allow", a.private_allow]
        if not scan_source(REPO, private):
            raise SystemExit("the source holds private terms: nothing built")
    else:
        print("private terms: NOT CHECKED (--no-private-terms)")
    # full paths: Godot reads a relative one from the project folder, not from where this was started
    out = Path(a.out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    godot = Path(a.godot).resolve()
    version = project_version(GAME / "project.godot")
    print(f"Battlespire Restored {version}, {a.platform}")
    if converter_version() != version:
        raise SystemExit(f"tools/bsre/release.py VERSION is {converter_version()!r}, project.godot says {version!r}")
    export = export_game(godot, PRESETS[a.platform], out / f"export-{a.platform}")
    left = pck_test_scripts(export / f"{PRODUCT}.pck")
    if left:
        raise SystemExit("the export holds test scripts: " + ", ".join(left))
    iscc = None
    if not a.no_installer:
        iscc = Path(a.iscc).resolve() if a.iscc else find_iscc()
        if iscc is None:
            raise SystemExit("Inno Setup 6 not found (see README.md Packaging); --no-installer builds the release folder only")
    templates = Path(a.templates).resolve() if a.templates else appdata() / "Godot" / "export_templates" / "4.7.2.stable"
    tpl = sorted(templates.glob("windows_release_x86_64*.exe"))
    if not tpl:
        raise SystemExit(f"no Windows release templates in {templates}")
    code = package(out, game_export=export, python_dir=Path(a.python_dir).resolve(), version=version, platform=a.platform,
                   game=Path(a.game).resolve() if a.game else None, iscc=iscc, engine_notices=engine_notices(godot), upstream=tpl,
                   converter_check=True, private=private)
    return code


if __name__ == "__main__":
    sys.exit(main())
