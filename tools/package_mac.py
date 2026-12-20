"""Build the macOS download of Battlespire Restored: BattlespireRestored-<version>-mac-experimental.dmg (Apple silicon).

  python3 tools/package_mac.py --godot <Godot 4.7.2 for macOS> --python-dir <fetch_tools.py python-mac>
      --innoextract <build_innoextract.sh output folder> [--out DIR]

Runs on a Mac (codesign and hdiutil come with macOS). Steps: export the app with Godot, check it holds no test
scripts, put the converter (its own Python, Pillow, numpy and tools/bsre, and
innoextract for GOG's installer) and the licence texts in the app's Resources,
sign it all again (ad hoc: there is no Apple certificate, so macOS asks the player once), check the signature and
that the packaged converter runs, and write the disk image. Nothing from the original game is in it.
"""
from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from package_release import (GAME, PRODUCT, REPO, TOOLS, _copy_converter, check_verified_manifest,  # noqa: E402
                             converter_version, engine_notices, notices_text, pck_test_scripts, project_version)

PRESET = "macOS"
APP = "Battlespire Restored.app"
VOLUME = "Battlespire Restored"      # game/scripts/mac_app.gd knows the image by this name
MACHO = (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe")


def run(*cmd, **kw) -> subprocess.CompletedProcess:
    r = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, errors="replace", **kw)
    if r.returncode != 0:
        raise SystemExit(f"{' '.join(str(c) for c in cmd[:4])} failed (exit {r.returncode})\n{r.stdout[-3000:]}{r.stderr[-3000:]}")
    return r


def export_app(godot: Path, dest: Path) -> Path:
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True)
    zp = dest / f"{PRODUCT}.zip"
    run(godot, "--headless", "--path", GAME, "--export-release", PRESET, zp, stdin=subprocess.DEVNULL, timeout=1800)
    run("ditto", "-x", "-k", zp, dest)
    zp.unlink()
    if not (dest / APP).is_dir():
        raise SystemExit(f"the export made no {APP}")
    return dest / APP


def macho_files(folder: Path) -> list[Path]:
    out = []
    for f in sorted(folder.rglob("*")):
        if f.is_file() and not f.is_symlink():
            with open(f, "rb") as h:
                if h.read(4) in MACHO:
                    out.append(f)
    return out


def keep_apple_silicon(app: Path) -> None:
    """Godot's template is for both kinds of Mac; the converter's Python is for Apple silicon, so the app is too."""
    for exe in sorted((app / "Contents" / "MacOS").iterdir()):
        run("lipo", exe, "-thin", "arm64", "-output", exe)


def add_converter(app: Path, python_dir: Path, inno: Path, notices: str) -> None:
    res = app / "Contents" / "Resources"
    shutil.copytree(python_dir, res / "converter" / "python", symlinks=True,
                    ignore=shutil.ignore_patterns("__pycache__", "*.pyc", "VERIFIED.json"))
    _copy_converter(res / "converter" / "app")
    shutil.copy2(inno / "innoextract", res / "converter" / "innoextract")
    (res / "THIRD-PARTY-NOTICES.txt").write_text(notices, encoding="utf-8")
    shutil.copyfile(REPO / "LICENSE", res / "LICENSE.txt")


def sign(app: Path) -> None:
    """Ad hoc, the parts first and the app last (its seal covers everything in it)."""
    for f in macho_files(app / "Contents" / "Resources"):
        run("codesign", "--force", "--sign", "-", f)
    run("codesign", "--force", "--sign", "-", "--preserve-metadata=identifier,entitlements", app)
    run("codesign", "--verify", "--deep", "--strict", app)


def check_converter(app: Path, version: str) -> None:
    """The packaged converter answers, started as the game starts it."""
    boot = re.search(r'^const BOOT := "(.*)"$', (GAME / "scripts" / "converter_runner.gd").read_text(encoding="utf-8"), re.M)
    conv = app / "Contents" / "Resources" / "converter"
    py = conv / "python" / "bin" / "python3"
    r = run(py, "-I", "-B", "-c", boot.group(1), conv / "app", "bsre.release", "version", timeout=120)
    if json.loads(r.stdout)["version"] != version:
        raise SystemExit(f"the packaged converter says {r.stdout!r}, not {version}")
    run(py, "-I", "-B", "-c", "import numpy, PIL.Image; print(numpy.ones((300, 300)) @ numpy.ones((300, 300)))", timeout=120)
    inno = conv / "innoextract"
    print(run(inno, "--version", timeout=60).stdout.splitlines()[0])
    for exe in (inno, py):      # only what comes with macOS, and nothing newer than the game itself needs
        libs = [x.split()[0] for x in run("otool", "-L", exe).stdout.splitlines()[1:]]
        strange = [x for x in libs if not x.startswith(("/usr/lib/", "/System/", "@executable_path", "@rpath"))]
        if strange:
            raise SystemExit(f"{exe.name} needs {strange}")
    least = re.search(r"minos (\d+)", run("otool", "-l", inno).stdout)
    if not least or int(least.group(1)) > 13:
        raise SystemExit(f"innoextract needs macOS {least and least.group(1)}")
    run("codesign", "--verify", "--deep", "--strict", app)      # running it changed nothing in the app


def disk_image(app: Path, readme: str, out: Path) -> Path:
    stage = out.parent / "dmg"
    if stage.exists():
        shutil.rmtree(stage)
    stage.mkdir()
    run("ditto", app, stage / APP)
    (stage / "Applications").symlink_to("/Applications")
    (stage / "How to install.txt").write_text(readme, encoding="utf-8")
    out.unlink(missing_ok=True)
    run("hdiutil", "create", "-volname", VOLUME, "-srcfolder", stage, "-fs", "HFS+", "-format", "UDZO", "-ov", out)
    shutil.rmtree(stage)
    return out


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--godot", required=True)
    ap.add_argument("--python-dir", required=True)
    ap.add_argument("--innoextract", required=True, help="the folder build_innoextract.sh made")
    ap.add_argument("--out", default=str(REPO / "build" / "release"))
    a = ap.parse_args(argv)
    if sys.platform != "darwin":
        raise SystemExit("this runs on a Mac")
    version = project_version(GAME / "project.godot")
    if converter_version() != version:
        raise SystemExit(f"tools/bsre/release.py VERSION is {converter_version()!r}, project.godot says {version!r}")
    python_dir, godot, out = Path(a.python_dir).resolve(), Path(a.godot).resolve(), Path(a.out).resolve()
    problems = check_verified_manifest(python_dir)
    if problems:
        raise SystemExit("the bundled Python is not the verified one:\n  " + "\n  ".join(problems[:20]))
    out.mkdir(parents=True, exist_ok=True)
    app = export_app(godot, out / "export-mac")
    left = [t for p in (app / "Contents" / "Resources").glob("*.pck") for t in pck_test_scripts(p)]
    if left:
        raise SystemExit("the export holds test scripts: " + ", ".join(left))
    site = python_dir / "lib" / "python3.12" / "site-packages"
    notices = notices_text(python_dir, engine_notices(godot), site=site, base="THIRD-PARTY-NOTICES-mac.txt",
                           python_licence=python_dir / "lib" / "python3.12" / "LICENSE.txt")
    keep_apple_silicon(app)
    inno = Path(a.innoextract).resolve()
    notices += f"\n\n{'=' * 78}\ninnoextract\n{'=' * 78}\n\n" + (inno / "LICENSE-innoextract.txt").read_text(encoding="utf-8")
    add_converter(app, python_dir, inno, notices)
    sign(app)
    check_converter(app, version)
    readme = (TOOLS / "release" / "README-mac.txt").read_text(encoding="utf-8").replace("{version}", version)
    dmg = disk_image(app, readme, out / f"{PRODUCT}-{version}-mac-experimental.dmg")
    print(f"disk image: {dmg} ({dmg.stat().st_size / 1e6:.1f} MB)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
