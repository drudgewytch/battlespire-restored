"""Build the Linux download of Battlespire Restored: BattlespireRestored-<version>-linux-x86_64-experimental.tar.gz.

  python3 tools/package_linux.py --godot <Godot 4.7.2 for Linux> --python-dir <fetch_tools.py python-linux>
      --innoextract <build_innoextract.sh output folder> [--out DIR]

Steps: export the game with Godot, check it holds no test scripts, put the converter (its own Python, Pillow, numpy and
tools/bsre, and innoextract for GOG's installer), the licence texts and the README beside it, check that the packaged
converter runs, and pack the folder. Nothing from the original game is in it.
"""
from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from package_release import (GAME, PRODUCT, REPO, TOOLS, _copy_converter, check_verified_manifest,  # noqa: E402
                             converter_version, engine_notices, notices_text, pck_test_scripts, project_version)

PRESET = "Linux"
EXE = f"{PRODUCT}.x86_64"
NEWEST_GLIBC = (2, 35)      # Ubuntu 22.04's: nothing in the download may need a newer one


def run(*cmd, **kw) -> subprocess.CompletedProcess:
    r = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, errors="replace", **kw)
    if r.returncode != 0:
        raise SystemExit(f"{' '.join(str(c) for c in cmd[:4])} failed (exit {r.returncode})\n{r.stdout[-3000:]}{r.stderr[-3000:]}")
    return r


def export_game(godot: Path, folder: Path) -> None:
    if folder.exists():
        shutil.rmtree(folder)
    folder.mkdir(parents=True)
    run(godot, "--headless", "--path", GAME, "--export-release", PRESET, folder / EXE, stdin=subprocess.DEVNULL, timeout=1800)
    for extra in folder.glob("*.sh"):      # the console wrapper
        extra.unlink()
    if sorted(f.name for f in folder.iterdir()) != [f"{PRODUCT}.pck", EXE]:
        raise SystemExit(f"unexpected export: {sorted(f.name for f in folder.iterdir())}")


def glibc_needed(f: Path) -> tuple[int, int]:
    found = re.findall(rb"GLIBC_(\d+)\.(\d+)", f.read_bytes())
    return max(((int(a), int(b)) for a, b in found), default=(0, 0))


def check_converter(folder: Path, version: str) -> None:
    """The packaged converter answers, started as the game starts it, and everything runs on older systems too."""
    boot = re.search(r'^const BOOT := "(.*)"$', (GAME / "scripts" / "converter_runner.gd").read_text(encoding="utf-8"), re.M)
    conv = folder / "converter"
    py = conv / "python" / "bin" / "python3"
    r = run(py, "-I", "-B", "-c", boot.group(1), conv / "app", "bsre.release", "version", timeout=120)
    if json.loads(r.stdout)["version"] != version:
        raise SystemExit(f"the packaged converter says {r.stdout!r}, not {version}")
    run(py, "-I", "-B", "-c", "import numpy, PIL.Image; print(numpy.ones((300, 300)) @ numpy.ones((300, 300)))", timeout=120)
    print(run(conv / "innoextract", "--version", timeout=60).stdout.splitlines()[0])
    libs = run("ldd", conv / "innoextract").stdout
    if re.search(r"libstdc|libboost|liblzma|libbz2|libz\.", libs):
        raise SystemExit(f"innoextract needs libraries a player may not have:\n{libs}")
    for f in sorted(folder.rglob("*")):
        if f.is_file() and not f.is_symlink() and f.open("rb").read(4) == b"\x7fELF" and glibc_needed(f) > NEWEST_GLIBC:
            raise SystemExit(f"{f.relative_to(folder)} needs glibc {glibc_needed(f)}")


def pack(folder: Path, out: Path) -> Path:
    def plain(t: tarfile.TarInfo) -> tarfile.TarInfo:
        t.uid = t.gid = 0      # not who built it
        t.uname = t.gname = ""
        return t
    out.unlink(missing_ok=True)
    with tarfile.open(out, "w:gz", compresslevel=9) as t:
        t.add(folder, arcname=folder.name, filter=plain)
    return out


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--godot", required=True)
    ap.add_argument("--python-dir", required=True)
    ap.add_argument("--innoextract", required=True, help="the folder build_innoextract.sh made")
    ap.add_argument("--out", default=str(REPO / "build" / "release"))
    a = ap.parse_args(argv)
    if sys.platform != "linux":
        raise SystemExit("this runs on Linux")
    version = project_version(GAME / "project.godot")
    if converter_version() != version:
        raise SystemExit(f"tools/bsre/release.py VERSION is {converter_version()!r}, project.godot says {version!r}")
    python_dir, godot, out = Path(a.python_dir).resolve(), Path(a.godot).resolve(), Path(a.out).resolve()
    inno = Path(a.innoextract).resolve()
    problems = check_verified_manifest(python_dir)
    if problems:
        raise SystemExit("the bundled Python is not the verified one:\n  " + "\n  ".join(problems[:20]))
    folder = out / "linux" / PRODUCT
    export_game(godot, folder)
    left = pck_test_scripts(folder / f"{PRODUCT}.pck")
    if left:
        raise SystemExit("the export holds test scripts: " + ", ".join(left))
    notices = notices_text(python_dir, engine_notices(godot), site=python_dir / "lib" / "python3.12" / "site-packages",
                           base="THIRD-PARTY-NOTICES-linux.txt", python_licence=python_dir / "lib" / "python3.12" / "LICENSE.txt")
    notices += f"\n\n{'=' * 78}\ninnoextract\n{'=' * 78}\n\n" + (inno / "LICENSE-innoextract.txt").read_text(encoding="utf-8")
    shutil.copytree(python_dir, folder / "converter" / "python", symlinks=True,
                    ignore=shutil.ignore_patterns("__pycache__", "*.pyc", "VERIFIED.json"))
    _copy_converter(folder / "converter" / "app")
    shutil.copy2(inno / "innoextract", folder / "converter" / "innoextract")
    (folder / "THIRD-PARTY-NOTICES.txt").write_text(notices, encoding="utf-8")
    shutil.copyfile(REPO / "LICENSE", folder / "LICENSE.txt")
    (folder / "README.txt").write_text((TOOLS / "release" / "README-linux.txt").read_text(encoding="utf-8")
                                       .replace("{version}", version), encoding="utf-8")
    check_converter(folder, version)
    tgz = pack(folder, out / f"{PRODUCT}-{version}-linux-x86_64-experimental.tar.gz")
    print(f"download: {tgz} ({tgz.stat().st_size / 1e6:.1f} MB)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
