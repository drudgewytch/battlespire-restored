"""The game's icon, made on the player's machine from their own install (no art ships with the remake).

The original game's own icon (SPIRE.ICO in the install folder, 48 x 48) recoloured gold: each pixel's brightness
picks a colour on a dark-bronze-to-pale-gold ramp, its transparency kept. Written to <out>/icon.png (256 x 256, the
48 px image scaled 5x with hard pixels, centred) and <out>/icon.ico (16, 32, 48 and 256 px), which the installer's
shortcuts, the game window and TrenchBroom's game list use.
"""
from __future__ import annotations

from pathlib import Path

SOURCE = "SPIRE.ICO"
# brightness 0 -> 0.5 -> 1: dark bronze, gold, pale gold
RAMP = ((40, 25, 5), (212, 160, 30), (255, 240, 170))


def _find_source(root: Path) -> Path | None:
    for p in Path(root).iterdir():
        if p.is_file() and p.name.upper() == SOURCE:
            return p
    return None


def gold(rgba: tuple[int, int, int, int]) -> tuple[int, int, int, int]:
    r, g, b, a = rgba
    lum = (0.3 * r + 0.59 * g + 0.11 * b) / 255.0
    lo, hi, t = (RAMP[0], RAMP[1], lum / 0.5) if lum < 0.5 else (RAMP[1], RAMP[2], (lum - 0.5) / 0.5)
    return tuple(int(round(lo[i] + t * (hi[i] - lo[i]))) for i in range(3)) + (a,)


def make_icon(root: Path, out: Path) -> bool:
    """Writes out/icon.png and out/icon.ico from the install at `root`. False (nothing written) without SPIRE.ICO."""
    from PIL import Image
    src = _find_source(Path(root))
    if src is None:
        print(f"   no {SOURCE} in {root}: the game keeps its plain icon")
        return False
    im = Image.open(src)
    if getattr(im, "ico", None) is not None:
        im = im.ico.getimage(max(im.ico.sizes()))
    im = im.convert("RGBA")
    im.putdata([gold(p) for p in im.getdata()])
    side = max(im.size)
    scale = max(1, 256 // side)
    big = im.resize((im.width * scale, im.height * scale), Image.NEAREST)
    canvas = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
    canvas.alpha_composite(big, ((256 - big.width) // 2, (256 - big.height) // 2))
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    canvas.save(out / "icon.png")
    canvas.save(out / "icon.ico", sizes=[(16, 16), (32, 32), (48, 48), (256, 256)])
    return True


def location_install(cfg: Path) -> str:
    """The game folder the game's data_location.cfg names (section data, key install), "" when none."""
    import re
    try:
        text = Path(cfg).read_text(encoding="utf-8")
    except OSError:
        return ""
    m = re.search(r'^\s*install\s*=\s*"((?:[^"\\]|\\.)*)"', text, re.M)
    return m.group(1).replace("\\\\", "\\").replace('\\"', '"') if m else ""


# ---------- the installed exe's own icon (Windows): the gold icon written into its icon resources ----------

RT_ICON, RT_GROUP_ICON = 3, 14


def ico_images(data: bytes) -> list[tuple[bytes, bytes]]:
    """An .ico file's images: (the 12-byte GRPICONDIRENTRY head without its id, the image bytes) per image."""
    import struct
    _res, typ, count = struct.unpack_from("<HHH", data, 0)
    if typ != 1 or count == 0:
        raise ValueError("not an icon file")
    out = []
    for i in range(count):
        w, h, colors, res, planes, bits, size, offset = struct.unpack_from("<BBBBHHII", data, 6 + 16 * i)
        out.append((struct.pack("<BBBBHHI", w, h, colors, res, planes, bits, size), data[offset:offset + size]))
    return out


def group_icon(images: list[tuple[bytes, bytes]], first_id: int) -> bytes:
    """The RT_GROUP_ICON resource for `images` stored as RT_ICON ids first_id, first_id + 1, ..."""
    import struct
    head = struct.pack("<HHH", 0, 1, len(images))
    return head + b"".join(e + struct.pack("<H", first_id + i) for i, (e, _img) in enumerate(images))


def _resources(exe: str) -> dict[int, list[tuple[object, int]]]:
    """The exe's icon and icon-group resources: type -> [(name (int id or str), language)]."""
    import ctypes
    from ctypes import wintypes
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    k.LoadLibraryExW.restype = wintypes.HMODULE
    k.LoadLibraryExW.argtypes = [wintypes.LPCWSTR, wintypes.HANDLE, wintypes.DWORD]
    found: dict[int, list] = {RT_ICON: [], RT_GROUP_ICON: []}
    LANGPROC = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HMODULE, ctypes.c_void_p, ctypes.c_void_p, wintypes.WORD,
                                  ctypes.c_void_p)
    NAMEPROC = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HMODULE, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p)
    k.EnumResourceNamesW.argtypes = [wintypes.HMODULE, ctypes.c_void_p, NAMEPROC, ctypes.c_void_p]
    k.EnumResourceLanguagesW.argtypes = [wintypes.HMODULE, ctypes.c_void_p, ctypes.c_void_p, LANGPROC, ctypes.c_void_p]
    mod = k.LoadLibraryExW(exe, None, 0x2)   # LOAD_LIBRARY_AS_DATAFILE
    if not mod:
        raise OSError(ctypes.get_last_error(), f"can't open {exe}")
    try:
        for typ in (RT_ICON, RT_GROUP_ICON):
            names = []

            def on_name(_m, _t, name, _p, names=names):
                names.append(name if name < 0x10000 else ctypes.wstring_at(name))
                return True
            k.EnumResourceNamesW(mod, typ, NAMEPROC(on_name), None)
            for name in names:
                key = ctypes.c_wchar_p(name) if isinstance(name, str) else ctypes.c_void_p(name)

                def on_lang(_m, _t, _n, lang, _p, name=name, typ=typ):
                    found[typ].append((name, lang))
                    return True
                k.EnumResourceLanguagesW(mod, typ, key, LANGPROC(on_lang), None)
    finally:
        k.FreeLibrary(wintypes.HMODULE(mod))
    return found


def set_exe_icon(exe: Path, ico: Path) -> bool:
    """Replaces the icon of `exe` (Windows only) with `ico`: every old icon image and group removed, the new group
    under the first old group's name and language (Explorer shows the first group). False when it couldn't."""
    import ctypes
    import sys
    from ctypes import wintypes
    if sys.platform != "win32" or not Path(exe).is_file() or not Path(ico).is_file():
        return False
    images = ico_images(Path(ico).read_bytes())
    old = _resources(str(exe))
    group_name, lang = old[RT_GROUP_ICON][0] if old[RT_GROUP_ICON] else (1, 0)
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    k.BeginUpdateResourceW.restype = wintypes.HANDLE
    k.BeginUpdateResourceW.argtypes = [wintypes.LPCWSTR, wintypes.BOOL]
    k.UpdateResourceW.argtypes = [wintypes.HANDLE, ctypes.c_void_p, ctypes.c_void_p, wintypes.WORD, ctypes.c_void_p,
                                  wintypes.DWORD]
    k.EndUpdateResourceW.argtypes = [wintypes.HANDLE, wintypes.BOOL]

    def key(name):
        return ctypes.c_wchar_p(name) if isinstance(name, str) else ctypes.c_void_p(name)
    h = k.BeginUpdateResourceW(str(exe), False)
    if not h:
        return False
    ok = True
    for typ in (RT_GROUP_ICON, RT_ICON):
        for name, lg in old[typ]:
            ok &= bool(k.UpdateResourceW(h, ctypes.c_void_p(typ), key(name), lg, None, 0))
    first = 1
    for i, (_e, img) in enumerate(images):
        buf = ctypes.create_string_buffer(img, len(img))
        ok &= bool(k.UpdateResourceW(h, ctypes.c_void_p(RT_ICON), ctypes.c_void_p(first + i), lang, buf, len(img)))
    grp = group_icon(images, first)
    buf = ctypes.create_string_buffer(grp, len(grp))
    ok &= bool(k.UpdateResourceW(h, ctypes.c_void_p(RT_GROUP_ICON), key(group_name), lang, buf, len(grp)))
    return bool(k.EndUpdateResourceW(h, not ok)) and ok
