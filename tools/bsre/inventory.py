"""Scan a Battlespire install and report what's there, so we know which decoders to build next.

Usage:  python -m bsre.inventory "C:/GOG Games/Battlespire" [--json out.json]
Reads files only; writes nothing unless --json is given.
"""
from __future__ import annotations

import argparse
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

from .bsa import BsaArchive


def sniff(head: bytes) -> str:
    if head[:4] in (b"BSIF", b"IFHD", b"BHDR"):
        return "bsi-image"
    if head[:2] == b"v2" or head[:2] == b"v3":
        return "3d-model"
    if head[:4] in (b"GNRL", b"STRU", b"OBJS"):
        return "bs6-level?"
    if head[:4] == b"RIFF":
        return "riff/wav"
    if head[4:6] in (b"\x11\xaf", b"\x12\xaf"):
        return "flc/fli-animation"
    return "unknown"


def scan(root: Path) -> dict:
    files = [p for p in root.rglob("*") if p.is_file()]
    by_ext = Counter(p.suffix.upper() or "(none)" for p in files)
    kinds = defaultdict(list)
    archives = {}
    for p in files:
        try:
            with p.open("rb") as fh:
                head = fh.read(16)
        except OSError:
            continue
        kinds[sniff(head)].append(str(p.relative_to(root)))
        if p.suffix.upper() == ".BSA":
            try:
                a = BsaArchive.open(p)
                inner = Counter(Path(e.name).suffix.upper() or "(none)" for e in a.entries)
                archives[str(p.relative_to(root))] = {
                    "type": {0x100: "named", 0x200: "numeric", None: "untyped"}[a.type],
                    "count": a.count,
                    "compressed": sum(1 for e in a.entries if e.compressed),
                    "inner_types": dict(inner.most_common()),
                    "sample": a.names()[:8],
                }
            except Exception as exc:  # report and keep going
                archives[str(p.relative_to(root))] = {"error": str(exc)}
    return {
        "root": str(root),
        "file_count": len(files),
        "total_bytes": sum(p.stat().st_size for p in files),
        "by_extension": dict(by_ext.most_common()),
        "by_sniffed_kind": {k: len(v) for k, v in kinds.items()},
        "examples": {k: v[:5] for k, v in kinds.items()},
        "archives": archives,
    }


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("root", type=Path)
    ap.add_argument("--json", type=Path)
    args = ap.parse_args(argv)
    report = scan(args.root)
    text = json.dumps(report, indent=2)
    if args.json:
        args.json.write_text(text)
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
