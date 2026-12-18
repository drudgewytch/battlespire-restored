# Making maps for Battlespire Restored

A guide for players. You can build your own levels and arenas, play them yourself, and share them with friends. Maps are made in **TrenchBroom**, a free level editor, using Battlespire's own textures and models.

You don't need to know any programming. If you've used a level editor before, you'll be at home. If not, the first section walks you through a tiny map from start to finish.

> Your maps never contain any of the original game. They only *name* textures, models, creatures and items, and each player's own copy of Battlespire fills them in. That's why anyone you share a map with needs the game too.

---

## What you need

- **Battlespire Restored**, installed and set up with your copy of Battlespire.
- **TrenchBroom** (free): download it from https://trenchbroom.github.io/ and install it. **Run it once and close it** before the next step, so it creates its settings folder.

## Set up (once)

1. Start Battlespire Restored and go to **OPTIONS > GENERAL > MAP MAKING**, then **SET UP**. This puts every Battlespire texture into TrenchBroom (made from your own game files), adds Battlespire as a game in TrenchBroom, and copies two example maps for you to look at. The panel tells you where everything went, including a **Game Path**. Keep it on screen.
2. Open TrenchBroom, open its **Preferences**, pick **Battlespire** in the list, and set its **Game Path** to the folder the panel showed (it ends in `mods\trenchbroom`).
3. Close Preferences. Choose **New map**, then **Battlespire**. You're ready.

If you ever reinstall or reconvert the game, run MAP MAKING again.

---

## Your first map, step by step

A single room you can walk around in. It takes about ten minutes.

1. **Make a floor.** Pick the brush tool and drag out a flat block, about 1024 x 1024 wide and 32 tall.
2. **Make the walls and ceiling.** Add four walls about 256 tall around the floor, and a ceiling on top. The room must be fully closed, with no gaps to the outside. *Tip:* TrenchBroom's **Hollow** command (in its CSG menu) turns one big block into a room in one go.
3. **Texture it.** Open the texture browser, pick a texture from the `battlespire` set and apply it to the faces. Every texture there comes from the original levels.
4. **Add a start.** Right-click inside the room and choose **Create Point Entity > info > info_player_start**. Place it a little above the floor. Its arrow is the way you'll face when you appear.
5. **Add a light.** Create a **light** entity near the ceiling. Set `radius` to about 600 and `brightness` to about 40 in the entity panel on the right.
6. **Save** the map (File > Save). Pick any name, such as `myroom`. Short names without spaces work best.
7. **Compile.** Choose **Run > Compile**, pick the **Battlespire Restored** profile and click **Compile**. A log shows what happened. Errors are explained in plain words.
8. **Play it.** Choose **Run > Launch** (the **Battlespire Restored** profile). The game starts straight into your map, with a test character. Press **F** to fly around freely (WASD to move, Space up, Q down, Shift faster, hold the right mouse button to look), and F again to walk.

Change something, save, compile, launch, repeat. That's the whole loop.

---

## Sizes, so things feel right

- 1 unit in TrenchBroom is 1 cm in the game.
- The player is **90** tall and **32** wide and climbs steps up to **29** high.
- A corridor is usually about **256** tall, a door about **192**.
- Texture scale **1** matches the original game's look.

---

## What kind of map is it?

Select the world (click empty space, then look at the entity panel for `worldspawn`) and set **`mode`**:

| `mode`                | The map is                                        | It needs                                                                                               |
| --------------------- | ------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| `N`                   | A campaign-style level (single play, co-op, team) | an `info_player_start`; for co-op, `info_player_blue` starts                                           |
| `D`                   | A deathmatch arena                                | `info_player_blue` starts (up to 8) and `info_player_respawn` points                                   |
| `D` (with red starts) | Deathmatch **and** Team vs Team                   | blue **and** red starts (`info_player_red`), plus respawn points                                       |
| `C`                   | Capture the Flag                                  | blue and red starts, plus one each of `ctf_flag_red`, `ctf_flag_blue`, `ctf_base_red`, `ctf_base_blue` |

Also on worldspawn: **`title`** is the name players see in the level list. **`code`** is a 4-letter short name. Set **`listed`** to 0 to keep a map out of the multiplayer lists while you build or test it (Run > Launch still opens it).

Players starting a match are spread over the starts at random, and respawn at the point furthest from their enemies, so give a deathmatch map plenty of both, spread around.

---

## Building blocks

Each of these is an entity: create it from the right-click menu, or select brushes and turn them into one (**right-click > Create Brush Entity**). Set its options in the entity panel. Most options are optional.

### Doors, lifts and buttons

- **Door:** make the door's brush a `func_door`. It opens when used and closes on the next use. `auto` 1 opens it when bumped. `close_after` (in ms) closes it by itself. `move` sets which way it slides, for example "0 0 192" to go up.
- **Lift:** a `func_plat` moves when stood on.
- **Button:** a `func_button` starts whatever it **targets** when used. Give the door a `targetname`, such as `gate1`, and the button `target` `gate1`. A door with a `targetname` only opens from its button.
- **Floor plates:** `trigger_step` fires its targets when stood on. `trigger_touch` fires when bumped into. `trigger_delay` waits `delay` ms first.
- **Teleporter:** point a trigger or button at an `info_teleport_destination`. Its arrow is the way you arrive facing.
- **Moving scenery:** `func_rotating` spins (set `speed` in degrees a second). Put a brush textured `special/origin` in it to choose the point it turns around.

### Items, chests and loot

- **Item on the floor:** `item_world` with `item` set to an item's name (for example "Long Sword"), or `random` set to `weapon`, `armour`, `potion`, `magic`, `arrows`, `scroll` or `any`.
  - `count` sets how many arrows lie in a stack.
  - In multiplayer, taken items come back after a while. Random ones come back as a new random item. Add `rand` 1 to a set item to give it a new material each time.
- **Chest or container:** a `prop_model` with `model` LGCHEST and `contents`, for example `random:weapon;random:potion`. Separate items with `;`.
- **Healing or magic pad:** `func_heal` restores `health` or `spell_points` by a percentage when touched or stood on.

### Creatures

- `monster_spawn` with `creature` set to a creature's name, such as "Skeleton".
- Leave `creature` empty to roll from the map's spawn table. Set worldspawn `creatures` (four creature types) and `chance`.
- **Path nodes:** creatures and bots find their way better with `path_node` entities on the floor around corners and through doorways. Nodes that can see each other link up by themselves.

### Light and atmosphere

- **light:** `radius`, `brightness` (the original levels use 20-60), and `_color` for a colored light (use TrenchBroom's color picker). `flicker` 1 makes it flicker like a torch.
- **Torch flames:** a `misc_flat` with `sprite` `flmw00`.
- **Sky:** worldspawn `sky` set to `SKY1`, `L2SKY`, `L5SKY` or `L6SKY`. A face textured `special/sky` shows the sky.
- **Fog:** worldspawn `fog` (`black`, `grey` or `blue`), `far` (where the view ends) and `fog_start`. `ambient` (0-16128) is the light everywhere.

### Water (and blood)

- A `func_water` brush: its top face is the water surface. Texture it `special/water`, or `special/blood` for red. Players swim, dive and run out of air as in the original.
- Worldspawn `water_color` tints the water, for example `#7a0a08` for a blood pool.
- One water level per map (and one per interior). Every `func_water` must share the same top height.

### Indoor areas (interiors)

Build a room away from the rest of the map, select its brushes and make them a `func_interior` with a `name`. Doors in and out are `func_interior_door` brushes that target an `info_interior_destination`. Interiors have their own light, fog and water, and their creatures wait until you come in.

### Writing your own text

- `func_plaque` shows its `text` when used.
- `func_riddle` asks its `question`. Typing one of its `answers` (comma-separated) fires its `target`.
- `item_book` is a book with your own `text` (add `scroll` 1 for a scroll). For long text, use `text_file` and a .txt file next to the map.

### Sigils

A `sigil` with a `letter` blocks the way until the player carries the matching amulet. Place the amulet with an `item_world` `amulet` "f", or in a chest as `amulet:f`.

### Special textures

| Texture | Use |
|---|---|
| `special/clip` | solid but invisible (railings, smoothing stairs) |
| `special/skip` | removes a face entirely |
| `special/trigger` | for trigger brushes |
| `special/origin` | the pivot of a turning object |
| `special/sky` | shows the sky |
| `special/water`, `special/blood` | water brushes |

---

## Keeping it fast

Modern lighting draws real shadows, and every light that casts shadows costs speed when things move near it.

- Give lights that don't need shadows `shadows` 0. They light the same and cost far less. This matters most where lights crowd together.
- Give anything that keeps moving (spinning wheels, turning props) `shadows` 0 too.
- Keep big open areas broken up with walls, so less is in view at once.

---

## Testing with other players and bots

- Your compiled maps appear in the game's level list when you **host a game** of the right kind: deathmatch maps under DEATHMATCH, and so on. Host one, add bots, and play.
- To play together, everyone needs **exactly the same map files**. The game checks this. A player who joins your game without your map (or with a different copy) is offered it, downloads it from you, and joins once their game has checked it against their own copy of Battlespire. Textures your map uses from your texture mods travel with it. Downloaded maps sit in `mods\maps\downloaded`, and CUSTOM MAPS can delete them.

---

## Sharing your map

1. In the game, go to **OPTIONS > GENERAL > SHARE A MAP**, choose your map and press **PACK**. It checks that nothing from the original game slipped in, then makes a zip next to your map's folder.
2. Share the zip. Players unzip it into `%APPDATA%\Battlespire Restored\mods\maps\`, so the map's folder sits there. Press Windows+R and paste that path to open it.
3. **When you update the map, give the zip a new version number**, such as MyArena-v2.zip, and ask everyone to update. Players with different versions can't play it together.

Never share the game's own files, or the `converted` folder.

---

## Learn from the examples

MAP MAKING copies two example maps into `mods\trenchbroom\examples`. Open them in TrenchBroom:

- **features_room.map**: one of everything above (doors, lifts, a riddle, a book, water, an interior, a sigil and more), with notes in the file. Open it in a text editor first to read the notes, because TrenchBroom drops them when it saves.
- **ctf_simple.map**: a small capture-the-flag arena.

---

## When something goes wrong

| Problem | Try this |
|---|---|
| TrenchBroom doesn't list Battlespire | Run TrenchBroom once, close it, then run MAP MAKING again |
| Textures show as missing in TrenchBroom | Check the Game Path in Preferences (it ends in `mods\trenchbroom`) |
| Compile stops with an error | Read the message: it names what is missing, usually the starts your map kind needs (see the table above) |
| The map isn't in the level list | Check its `mode`. Deathmatch maps only show under DEATHMATCH (and Team vs Team with red starts). A map with `listed` 0 never shows |
| You fall out of the world | Usually a gap in the floor or walls, or a start placed inside a brush. Lift the start a little |
| It runs slowly | See "Keeping it fast" |
| Friends can't join your game on it | Make sure everyone has the same version of the map |

Not yet possible in your own maps: creatures that talk.
