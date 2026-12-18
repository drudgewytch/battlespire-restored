"""NODES.* files: the AI path network named in LEVELS.TXT (read from GAME.EXE's loader).

u32 node count, then per node a u32 record size and the record:
  +0x00, +0x04  runtime pointers (A* links)      +0x08..+0x10  x, y, z floats (level units)
  +0x14         u32 id (unused by the AI code read so far; reused at runtime for A* costs)
  +0x20         u16 area id                       +0x22  u16 index (rewritten on load)
  +0x24         u8 neighbour count, then count x (u16 distance, u16 node)
"""
from __future__ import annotations

import struct
from dataclasses import dataclass


@dataclass(frozen=True)
class Node:
    pos: tuple[float, float, float]
    area: int
    links: list[tuple[int, int]]   # (node, distance in level units)


def parse_nodes(data: bytes) -> list[Node]:
    count = struct.unpack_from("<I", data)[0]
    o, out = 4, []
    for k in range(count):
        size = struct.unpack_from("<I", data, o)[0]
        rec = data[o + 4:o + 4 + size]
        if len(rec) < 0x25 or size != 0x25 + 4 * rec[0x24]:
            raise ValueError(f"node {k}: record size {size} doesn't match its neighbour count")
        links = [struct.unpack_from("<HH", rec, 0x25 + 4 * i)[::-1] for i in range(rec[0x24])]
        out.append(Node(struct.unpack_from("<3f", rec, 8), struct.unpack_from("<H", rec, 0x20)[0], links))
        o += 4 + size
    return out


def nodes_json(nodes: list[Node]) -> list[dict]:
    from .level import to_godot_point
    return [{"pos": [round(v, 4) for v in to_godot_point(n.pos)], "area": n.area,
             "links": [list(l) for l in n.links]} for n in nodes]
