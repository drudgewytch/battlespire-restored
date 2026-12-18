# Example maps

Two example maps to open in TrenchBroom and learn from. They are our own work: brushes, entity settings and the names of the game's textures. They hold nothing from the original game. Each player's own converted copy of Battlespire fills in the textures and models.

## ctf_simple.map: "Simple Flags" (capture the flag)

A small, symmetric arena, about 41 x 13 m, with blue in the west and red in the east.

- **Bases.** Each team's flag stands at the back under its banner (FLAG00 blue, FLAG01 red), next to the base you score at. Each side also has 8 team starts, 2 respawn points, a healing potion and a spell-point potion.
- **The corridor.** A floor-level route from one base through the middle hall to the other.
- **The walkway.** A ramp runs up each base's north wall to a landing, then a high walkway crosses the middle hall as a wooden balcony. A short bow and arrows lie at each end of the balcony.
- **The middle hall.** 512 units high, with four pillars. A platform with a long sword stands a running jump away from the balcony's edge. Even a weak character can make it with a run-up, but not from a standing jump. A small lava pit in the south half is shallow enough to step out of, and a flag dropped in it goes straight home.
- **Lights.** 13, over the bases, the flags, the routes, the hall and the pit.

## features_room.map: "Feature Room"

One of every entity and level feature the map kit offers (the flag entities are in ctf_simple.map). It's a courtyard about 10 x 10 m, with a corridor, a vault, an alcove, a cellar and a machine hall around it. It is a map for learning and testing, so it isn't offered when you host a multiplayer game (its `listed` is 0).

- **Courtyard.** Open to the sky, with grey fog. A plaque on the south wall by the start, and the amulet of F in the south-west corner.
- **Pool.** A deep pool (a `func_water`) to swim and dive in. Watch the air bar.
- **North.** A corridor barred by sigil F, then a vault holding a scroll.
- **East.** A door that opens when you answer the riddle beside it, then an alcove holding a book. The book's text is in `features_room_book.txt`.
- **West.** A door into the cellar, an interior with its own dim light, fog, ankle-deep water, a creature and a door back out.
- **South, the machine hall.** Through a door you use. Inside:
  - a lift up to a ledge with a random magic item and an invisible railing (`special/clip`)
  - a button that opens a closet holding a creature from the spawn table
  - a step plate that opens a gate after a short delay, onto a teleporter back to the courtyard (`special/trigger`)
  - a turning wheel (`special/origin` sets its pivot)
  - a healing pad, and a magic pad that only works in single play
  - a pillar (`func_wall`), a torch flame, a barrel to search and a plaque on a stand
  - a sword, a spell-point potion and a random weapon
  - a shallow lava pit
  - a blue start, a red start and a respawn point
- **Path nodes.** Thirteen, around the courtyard, up the corridor into the vault and into the hall.
- **Lights.** Seven, plus one in the cellar.
- **Notes.** Every entity has a `//` note above it saying what it shows. Read them in a text editor first, because TrenchBroom drops them when it saves.

## Trying them

Open either map in TrenchBroom, then use **Run > Compile** and **Run > Launch** as for your own maps. You can also open the Feature Room from the game's **CUSTOM MAPS** screen and press **TEST**.

The two `make_*.py` scripts wrote these maps. If you change a map by hand in TrenchBroom, just keep your copy and ignore the script.
