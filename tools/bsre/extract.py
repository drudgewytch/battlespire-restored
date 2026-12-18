"""Unpack a Battlespire install into a working folder and convert what we can decode.

Usage:  python -m bsre.extract "C:/GOG Games/Battlespire" out_dir [--no-convert | --png-only]
  out_dir/raw/<archive>/<file>     every file from every .BSA (decompressed)
  out_dir/png/...                   BSI images -> PNG (needs Pillow)
  out_dir/obj/...                   .3D models -> OBJ
  out_dir/json/...                  .BS6 levels -> JSON
  out_dir/errors.txt                anything that failed to decode, for the next round of fixes
--png-only (a player's conversion): only png/ (and errors.txt), the one folder the game reads.
--strict: exit 1 when anything failed to decode (a player's conversion stops instead of missing textures).
Never writes inside the game folder.
"""
from __future__ import annotations

import argparse
import json
import sys
import traceback
from pathlib import Path

from .b3d import parse_3d
from .bs6 import parse_bs6, summary
from .bsa import BsaArchive
from .bsi import parse_bsi, to_png


def convert(name: str, data: bytes, rel: Path, out: Path, errors: list[str], png_only: bool = False) -> None:
    ext = Path(name).suffix.upper()
    if png_only and not (ext == ".BSI" or data[:4] in (b"BSIF", b"IFHD")):
        return
    try:
        if ext == ".BSI" or data[:4] in (b"BSIF", b"IFHD"):
            imgs = parse_bsi(data)
            for k, img in enumerate(imgs):
                dst = out / "png" / rel.with_suffix(f".{k}.png" if len(imgs) > 1 else ".png")
                dst.parent.mkdir(parents=True, exist_ok=True)
                to_png(img, str(dst))
        elif ext == ".3D":
            dst = out / "obj" / rel.with_suffix(".obj")
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_text(parse_3d(data).to_obj())
        elif ext == ".BS6":
            nodes = parse_bs6(data)
            dst = out / "json" / rel.with_suffix(".json")
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_text(json.dumps({"summary": summary(nodes), "tree": nodes}, indent=1))
    except Exception:
        errors.append(f"{rel}: {traceback.format_exc(limit=2).strip()}")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("root", type=Path)
    ap.add_argument("out", type=Path)
    ap.add_argument("--no-convert", action="store_true")
    ap.add_argument("--png-only", action="store_true", help="write png/ only: no raw/, json/, obj/")
    ap.add_argument("--strict", action="store_true", help="exit 1 when any file failed to decode")
    args = ap.parse_args(argv)
    root, out = args.root.resolve(), args.out.resolve()
    if out == root or root in out.parents:
        print("Refusing to write inside the game folder.", file=sys.stderr)
        return 2
    errors: list[str] = []
    done = 0
    for p in sorted(root.rglob("*")):
        if not p.is_file():
            continue
        rel_file = p.relative_to(root)
        if p.suffix.upper() == ".BSA":
            try:
                arc = BsaArchive.open(p)
            except Exception as exc:
                errors.append(f"{rel_file}: {exc}")
                continue
            for e in arc.entries:
                rel = rel_file.with_suffix("") / e.name
                try:
                    data = arc.read(e)
                except Exception as exc:
                    errors.append(f"{rel}: read failed: {exc}")
                    continue
                if not args.png_only:
                    dst = out / "raw" / rel
                    dst.parent.mkdir(parents=True, exist_ok=True)
                    dst.write_bytes(data)
                if not args.no_convert:
                    convert(e.name, data, rel, out, errors, args.png_only)
                done += 1
        elif not args.no_convert and p.suffix.upper() in (".BSI", ".3D", ".BS6"):
            convert(p.name, p.read_bytes(), rel_file, out, errors, args.png_only)
            done += 1
    out.mkdir(parents=True, exist_ok=True)
    (out / "errors.txt").write_text("\n\n".join(errors))
    print(f"processed {done} files, {len(errors)} errors (see {out / 'errors.txt'})")
    if args.strict and errors:
        print(errors[0], file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
