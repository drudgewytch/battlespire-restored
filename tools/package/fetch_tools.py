"""Fetch and verify the tools a Windows release is built with. Nothing is used before it verifies.

  python tools/package/fetch_tools.py godot             # the Godot editor (Windows) -> build/package-cache/godot
  python tools/package/fetch_tools.py godot-templates   # Godot's export templates -> %APPDATA%\\Godot\\export_templates
  python tools/package/fetch_tools.py python            # embedded CPython + Pillow + numpy -> build/package-cache
  python tools/package/fetch_tools.py innosetup         # Inno Setup 6, installed per user, silently
For the macOS app (on a Mac):
  python3 tools/package/fetch_tools.py godot-mac        # the Godot editor -> build/package-cache/godot-mac
  python3 tools/package/fetch_tools.py godot-templates  # the same templates -> ~/Library/Application Support/Godot
  python3 tools/package/fetch_tools.py python-mac       # standalone CPython + Pillow + numpy -> build/package-cache
For the Linux download (on Linux):
  python3 tools/package/fetch_tools.py godot-linux      # the Godot editor -> build/package-cache/godot-linux
  python3 tools/package/fetch_tools.py godot-templates  # the same templates -> ~/.local/share/godot
  python3 tools/package/fetch_tools.py python-linux     # standalone CPython + Pillow + numpy -> build/package-cache

Versions, URLs and checksums are pinned in tools/package/pins.json; wheels in requirements-embed.txt (pip's
hash-checking mode). Downloads are cached under build/package-cache/ (git-ignored) and checked on every use:
- Godot and its templates: SHA-512 against the pin and against the release's own SHA512-SUMS.txt.
- Embedded Python: SHA-256 against the pin (taken after checking python.org's PGP signature, pins.json "pgp").
- Inno Setup: SHA-256 against the pin and a valid Authenticode signature from one of the pinned signers
  (PowerShell Get-AuthenticodeSignature) before it runs; otherwise it stops.
Runs on Windows, or in WSL calling the Windows programs.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
CACHE = REPO / "build" / "package-cache"
PINS = json.loads((HERE / "pins.json").read_text(encoding="utf-8"))
sys.path.insert(0, str(REPO / "tools"))
from package_release import IS_WSL, win, write_verified_manifest  # noqa: E402


class VerifyError(Exception):
    pass


def digest(path: Path, algo: str) -> str:
    h = hashlib.new(algo)
    with open(path, "rb") as f:
        while b := f.read(1 << 20):
            h.update(b)
    return h.hexdigest()


def check_digest(path: Path, algo: str, expected: str) -> None:
    got = digest(path, algo)
    if got.lower() != expected.lower():
        raise VerifyError(f"{path.name}: {algo} {got} does not match the pinned {expected}")


def sums_entry(sums_text: str, name: str) -> str:
    """The checksum a SHA512-SUMS.txt style file gives for `name`."""
    for line in sums_text.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[1].lstrip("*") == name:
            return parts[0]
    raise VerifyError(f"{name} is not listed in the checksum file")


def signer_ok(status: str, subject: str, signers: list[str]) -> bool:
    return status == "Valid" and any(s.lower() in subject.lower() for s in signers)


def safe_members(z: zipfile.ZipFile, prefix: str = "") -> list[zipfile.ZipInfo]:
    out = []
    for i in z.infolist():
        n = i.filename
        if n.startswith("/") or "\\" in n or ".." in n.split("/") or not n.startswith(prefix):
            raise VerifyError(f"unsafe archive entry {n!r}")
        out.append(i)
    return out


def fetch(url: str, dest: Path) -> Path:
    if dest.is_file():
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_name(dest.name + ".part")
    print(f"downloading {url}")
    with urllib.request.urlopen(url, timeout=120) as r, open(tmp, "wb") as f:
        shutil.copyfileobj(r, f, 1 << 20)
    tmp.replace(dest)
    return dest


def windows_env(name: str) -> str:
    if IS_WSL:
        v = subprocess.run(["cmd.exe", "/c", f"echo %{name}%"], capture_output=True, text=True, cwd="/mnt/c").stdout.strip()
        return subprocess.run(["wslpath", v], capture_output=True, text=True).stdout.strip()
    return os.environ[name]


# ---------- the three tools ----------

def godot() -> Path:
    p = PINS["godot"]
    zp = fetch(p["url"], CACHE / "godot" / p["url"].rsplit("/", 1)[1])
    check_digest(zp, "sha512", p["sha512"])
    with zipfile.ZipFile(zp) as z:
        z.extractall(zp.parent, safe_members(z))
    exe = zp.parent / p["console"]
    if not exe.is_file():
        raise SystemExit(f"{zp.name} holds no {p['console']}")
    print(f"Godot ready: {exe}")
    return exe


def godot_templates(appdata: Path | None = None) -> Path:
    p = PINS["godot_templates"]
    tpz = fetch(p["url"], CACHE / "godot" / p["url"].rsplit("/", 1)[1])
    sums = fetch(p["sums_url"], CACHE / "godot" / "SHA512-SUMS.txt").read_text(encoding="utf-8")
    check_digest(tpz, "sha512", p["sha512"])
    check_digest(tpz, "sha512", sums_entry(sums, tpz.name))
    linux = appdata is None and sys.platform == "linux" and not IS_WSL
    if appdata is None:
        appdata = (Path.home() / "Library/Application Support" if sys.platform == "darwin"
                   else Path.home() / ".local/share" if linux else windows_env("APPDATA"))
    dest = Path(appdata) / ("godot" if linux else "Godot") / "export_templates" / p["version"]
    with zipfile.ZipFile(tpz) as z:
        members = safe_members(z, "templates/")
        if z.read("templates/version.txt").decode().strip() != p["version"]:
            raise VerifyError("the templates' version.txt does not match")
        dest.mkdir(parents=True, exist_ok=True)
        for i in members:
            if i.is_dir():
                continue
            out = dest / i.filename[len("templates/"):]
            out.parent.mkdir(parents=True, exist_ok=True)
            with z.open(i) as s, open(out, "wb") as f:
                shutil.copyfileobj(s, f, 1 << 20)
    print(f"export templates installed: {dest}")
    return dest


def python_embed(out: Path | None = None) -> Path:
    p = PINS["python_embed"]
    zp = fetch(p["url"], CACHE / "python" / p["url"].rsplit("/", 1)[1])
    check_digest(zp, "sha256", p["sha256"])
    out = out or CACHE / f"python-{p['version']}-embed-amd64"
    if out.exists():
        shutil.rmtree(out)
    with zipfile.ZipFile(zp) as z:
        safe_members(z)
        z.extractall(out)
    site = out / "Lib" / "site-packages"
    subprocess.run([sys.executable, "-I", "-m", "pip", "install", "--target", str(site), "--platform", "win_amd64",
                    "--python-version", p["version"].rsplit(".", 1)[0], "--implementation", "cp", "--abi",
                    "cp" + "".join(p["version"].split(".")[:2]), "--only-binary=:all:", "--require-hashes",
                    "--no-deps", "--no-compile", "--disable-pip-version-check", "-r", str(REPO / p["requirements"])],
                   check=True)
    shutil.rmtree(site / "bin", ignore_errors=True)   # console-script launchers for the build machine: not shipped
    write_verified_manifest(out)                      # package_release.py checks the folder against it
    print(f"embedded Python ready: {out}")
    return out


def godot_mac() -> Path:
    p = PINS["godot_mac"]
    zp = fetch(p["url"], CACHE / "godot-mac" / p["url"].rsplit("/", 1)[1])
    check_digest(zp, "sha512", p["sha512"])
    subprocess.run(["ditto", "-x", "-k", str(zp), str(zp.parent)], check=True)   # keeps the app's links and modes
    exe = zp.parent / p["exe"]
    if not exe.is_file():
        raise SystemExit(f"{zp.name} holds no {p['exe']}")
    print(f"Godot ready: {exe}")
    return exe


def godot_linux() -> Path:
    p = PINS["godot_linux"]
    zp = fetch(p["url"], CACHE / "godot-linux" / p["url"].rsplit("/", 1)[1])
    check_digest(zp, "sha512", p["sha512"])
    with zipfile.ZipFile(zp) as z:
        z.extractall(zp.parent, safe_members(z))
    exe = zp.parent / p["exe"]
    exe.chmod(0o755)
    print(f"Godot ready: {exe}")
    return exe


# not used by the converter: the installer tools, the window toolkit, the test suites
UNIX_PYTHON_DROP = ["include", "share", "lib/pkgconfig", "lib/itcl*", "lib/tcl*", "lib/tk*", "lib/thread*", "lib/libtcl*", "lib/libtk*",
                   "lib/python3.12/ensurepip", "lib/python3.12/idlelib", "lib/python3.12/tkinter", "lib/python3.12/turtledemo",
                   "lib/python3.12/lib2to3", "lib/python3.12/test", "lib/python3.12/config-*", "lib/python3.12/site-packages/pip*",
                   "lib/python3.12/lib-dynload/_tkinter*", "bin/pip*", "bin/idle*", "bin/2to3*", "bin/pydoc*", "bin/python3*-config"]


def python_mac(out: Path | None = None) -> Path:
    # macosx_11_0: numpy's macosx_14_0 wheel would need a newer macOS than the game does
    return python_standalone("python_mac", "mac-arm64", "macosx_11_0_arm64", out)


def python_linux(out: Path | None = None) -> Path:
    return python_standalone("python_linux", "linux-x86_64", "manylinux_2_28_x86_64", out)


def python_standalone(pin: str, name: str, wheels: str, out: Path | None) -> Path:
    import tarfile
    p = PINS[pin]
    tgz = fetch(p["url"], CACHE / pin.replace("_", "-") / p["file"])
    check_digest(tgz, "sha256", p["sha256"])
    out = out or CACHE / f"python-{p['version']}-{name}"
    if out.exists():
        shutil.rmtree(out)
    tmp = out.with_name(out.name + ".unpack")
    shutil.rmtree(tmp, ignore_errors=True)
    with tarfile.open(tgz) as t:
        t.extractall(tmp, filter="data")
    (tmp / "python").rename(out)
    tmp.rmdir()
    site = out / "lib" / "python3.12" / "site-packages"
    for pattern in UNIX_PYTHON_DROP:
        for f in out.glob(pattern):
            shutil.rmtree(f) if f.is_dir() and not f.is_symlink() else f.unlink()
    subprocess.run([sys.executable, "-I", "-m", "pip", "install", "--target", str(site), "--platform", wheels,
                    "--python-version", "3.12", "--implementation", "cp", "--abi", "cp312", "--only-binary=:all:",
                    "--require-hashes", "--no-deps", "--no-compile", "--disable-pip-version-check", "-r",
                    str(REPO / p["requirements"])], check=True)
    shutil.rmtree(site / "bin", ignore_errors=True)
    write_verified_manifest(out)
    print(f"Python ready: {out}")
    return out


def authenticode(path: Path) -> tuple[str, str]:
    quoted = "'" + win(path).replace("'", "''") + "'"
    ps = (f"$s = Get-AuthenticodeSignature -LiteralPath {quoted}; "
          "Write-Output $s.Status; Write-Output $s.SignerCertificate.Subject")
    # started from PowerShell 7 (a GitHub build machine), Windows PowerShell inherits its module path, and the command
    # fails to load: without PSModulePath it finds its own modules
    env = {k: v for k, v in os.environ.items() if k.upper() != "PSMODULEPATH"}
    r = subprocess.run(["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", ps],
                       capture_output=True, text=True, check=True, env=env)
    if not r.stdout.strip():
        raise VerifyError(f"{path.name}: the signature could not be read: {r.stderr.strip()[:300]}")
    lines = [x.strip() for x in r.stdout.splitlines() if x.strip()] + ["", ""]
    return lines[0], lines[1]


def innosetup() -> Path:
    p = PINS["innosetup"]
    exe = fetch(p["url"], CACHE / "innosetup" / p["url"].rsplit("/", 1)[1])
    check_digest(exe, "sha256", p["sha256"])
    status, subject = authenticode(exe)
    if not signer_ok(status, subject, p["signers"]):
        raise VerifyError(f"{exe.name}: Authenticode {status}, signer {subject!r}; expected a valid signature from "
                          f"{' / '.join(p['signers'])}. Not run.")
    dest = Path(windows_env("LOCALAPPDATA")) / "Programs" / "Inno Setup 6"
    subprocess.run([str(exe), "/CURRENTUSER", "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/SP-",
                    f"/DIR={win(dest)}"], check=True)
    iscc = dest / "ISCC.exe"
    if not iscc.is_file():
        raise SystemExit(f"Inno Setup installed, but {iscc} is missing")
    print(f"Inno Setup ready: {iscc}")
    return iscc


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("tool", choices=["godot", "godot-templates", "python", "innosetup", "godot-mac", "python-mac", "godot-linux", "python-linux"])
    ap.add_argument("--out", help="python: the folder to make (default build/package-cache/python-<version>-embed-amd64)")
    a = ap.parse_args(argv)
    try:
        if a.tool == "godot":
            godot()
        elif a.tool == "godot-templates":
            godot_templates()
        elif a.tool == "python":
            python_embed(Path(a.out) if a.out else None)
        elif a.tool == "godot-mac":
            godot_mac()
        elif a.tool == "python-mac":
            python_mac(Path(a.out) if a.out else None)
        elif a.tool == "godot-linux":
            godot_linux()
        elif a.tool == "python-linux":
            python_linux(Path(a.out) if a.out else None)
        else:
            innosetup()
    except VerifyError as e:
        print(f"VERIFY FAILED: {e}")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
