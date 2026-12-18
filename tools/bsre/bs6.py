"""Battlespire level files (.BS6): a tree of chunks, char[4] tag + uint32 LE length + payload.

Group tags contain child chunks; leaf tags hold values. Tag meanings below are guesses from
Ariscop's bs6tool (public domain); confirm against real levels.
"""
from __future__ import annotations

import struct

GROUPS = {"GNRL", "TEXI", "STRU", "SNAP", "VIEW", "CTRL", "LINK", "OBJS", "OBJD",
          "LITS", "LITD", "FLAS", "FLAD"}
INT32 = {"RADI", "IDNB", "IDTY", "BRIT", "SELE", "SCAL", "AMBI", "IDFI", "BITS", "WATR"}
POINT = {"POSI", "OFST", "CENT", "ANGS"}
STRINGS = {"FILN", "DIRN"}


def _cstr(b: bytes) -> str:
    return b.split(b"\x00", 1)[0].decode("ascii", "replace")


def parse_chunks(data: bytes) -> list[dict]:
    out = []
    i = 0
    n = len(data)
    while i + 8 <= n:
        tag = data[i:i + 4].decode("ascii", "replace")
        length = struct.unpack_from("<I", data, i + 4)[0]
        payload = data[i + 8:i + 8 + length]
        i += 8 + length
        node: dict = {"tag": tag, "length": length}
        if tag in GROUPS:
            node["children"] = parse_chunks(payload)
        elif tag in INT32 and length == 4:
            node["value"] = struct.unpack("<i", payload)[0]
        elif tag in POINT and length == 12:
            node["value"] = list(struct.unpack("<3i", payload))
        elif tag == "BBOX" and length == 24:
            node["value"] = [list(p) for p in struct.iter_unpack("<3i", payload)]
        elif tag in STRINGS:
            node["value"] = _cstr(payload)
        elif tag == "LFIL" and length % 260 == 0:
            node["value"] = [_cstr(payload[k:k + 260]) for k in range(0, length, 260)]
        else:
            node["raw_hex"] = bytes(payload[:64]).hex()
            if length > 64:
                node["raw_truncated"] = True
        out.append(node)
    return out


def parse_bs6(raw: bytes) -> list[dict]:
    return parse_chunks(raw)


def walk(nodes: list[dict], tag: str):
    """Yield every node with the given tag, depth-first."""
    for n in nodes:
        if n["tag"] == tag:
            yield n
        yield from walk(n.get("children", []), tag)


def summary(nodes: list[dict]) -> dict:
    counts: dict[str, int] = {}

    def visit(ns):
        for n in ns:
            counts[n["tag"]] = counts.get(n["tag"], 0) + 1
            visit(n.get("children", []))
    visit(nodes)
    files = sorted({n["value"] for n in walk(nodes, "FILN") if n.get("value")})
    return {"tag_counts": dict(sorted(counts.items())), "referenced_files": files}
