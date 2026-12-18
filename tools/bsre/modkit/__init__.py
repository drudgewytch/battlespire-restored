"""The modkit: TrenchBroom maps to the game's map format, setup, packing.

Nothing else of the repo is there; the converted data, the game's executable and the user folder come in as
arguments from the game.
"""
from __future__ import annotations

from pathlib import Path

# Beside bsre/ in a package (paths relative to tools/ and to converter/app/): the TrenchBroom game files, the
# example maps with their book text, and the "no game bytes" scanner `pack` runs.
PACKAGE_GLOBS = ("modkit/trenchbroom/GameConfig.cfg", "modkit/trenchbroom/Battlespire.fgd",
                 "modkit/examples/*.map", "modkit/examples/*.txt", "modkit/examples/README.md", "release_scan.py")


def package_files(tools: Path) -> list[str]:
    """The files of PACKAGE_GLOBS under `tools`, as sorted posix paths relative to it."""
    out: set[str] = set()
    for g in PACKAGE_GLOBS:
        out.update(p.relative_to(tools).as_posix() for p in Path(tools).glob(g) if p.is_file())
    return sorted(out)
