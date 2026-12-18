<p align="center"><img src="docs/images/banner.jpg" alt="Battlespire Restored" width="100%"></p>

<p align="center"><strong>An unofficial fan restoration of An Elder Scrolls Legend: Battlespire</strong><br>The 1997 game, ported to Godot to run natively on modern Windows, with online multiplayer, bots and a map kit.</p>

<p align="center"><a href="../../releases/latest"><img src="docs/images/install.svg" alt="Download for Windows" width="315"></a></p>

<p align="center"><strong>Alpha 0.12.1</strong> &nbsp;·&nbsp; Windows x64 &nbsp;·&nbsp; Requires Battlespire from GOG or Steam<br><br><img src="docs/images/godot.png" alt="" width="20" height="20" align="top"> Built with Godot</p>

<p align="center"><a href="#install">Install</a> &nbsp;·&nbsp; <a href="#multiplayer">Multiplayer</a> &nbsp;·&nbsp; <a href="#make-maps">Make maps</a> &nbsp;·&nbsp; <a href="#report-a-bug">Report a bug</a></p>

<p align="center">
<a href="docs/images/red-hall.jpg"><img src="docs/images/red-hall.jpg" alt="A scamp in a hall of red-lit windows" width="49%"></a>
<a href="docs/images/windmill.jpg"><img src="docs/images/windmill.jpg" alt="A windmill on a green hill, with a town fading into the fog" width="49%"></a>
</p>

<p align="center"><em>An unofficial fan project, not affiliated with or endorsed by Bethesda Softworks or ZeniMax Media.<br>No files from the original game are in this repository or in the download.</em></p>

## Explore the campaign

The whole 1997 campaign is here. Build your own character, then fight, cast and talk your way through the Battlespire and the realms beyond it.

Dozens of the original's bugs are fixed along the way. Stealth, spells and summons now work as intended, and you're far less likely to get stuck or lose loot.

Play at up to 4K with an adjustable field of view, finer mouse control, autosave and quick save, readable text, accessibility settings and a Difficulty setting. **ALL ORIGINAL** puts most of the 1997 look and rules back in one click.

## Install

1. Install *An Elder Scrolls Legend: Battlespire* from GOG or Steam.
2. Download `BattlespireRestored-Setup-<version>.exe` from the [latest release](../../releases/latest).
3. Run it and point it at your Battlespire folder. It converts the game's data once, which takes 2 to 10 minutes.
4. Play from the Start menu or the desktop shortcut.

The installer isn't code-signed, so Windows may warn about it: choose "More info", then "Run anyway". Check the SHA-256 against the one on the release page if you like.

From 0.12.1 on, GitHub builds the installer from the source in this repository and signs a record of it. To check your download with the [GitHub CLI](https://cli.github.com):

```
gh attestation verify BattlespireRestored-Setup-<version>.exe --repo drudgewytch/battlespire-restored
```

> [!IMPORTANT]
> **This is an alpha.** I've played the campaign through from start to finish. Multiplayer has been playtested online. Every player and every character plays differently, though, so bug reports are very welcome, especially from the later levels.
>
> Keep a backup of your saves, since later versions may not load them. Saves, settings, logs and mods live in `%APPDATA%\Battlespire Restored`.

## Multiplayer

<p align="center">
<a href="docs/images/co-op.jpg"><img src="docs/images/co-op.jpg" alt="Co-op in a town square, with a fighter and a figure wreathed in blue flame" width="49%"></a>
<a href="docs/images/capture-the-flag.jpg"><img src="docs/images/capture-the-flag.jpg" alt="A red and a blue fighter crossing swords under the blue flag" width="49%"></a>
</p>

**Co-op.** Start the campaign with friends or load a save. Players can drop in and out, and return later as their saved characters.

**Arenas.** Play deathmatch, team games or Capture the Flag, and join matches that have already started. Bots with their own personalities and skill levels fill the empty slots.

Host from the Multiplayer menu, or join from the server browser or with a join code. Nobody has to forward ports. To run a server around the clock for up to 8 players, see [DEDICATED-SERVERS.md](DEDICATED-SERVERS.md).

## Make maps

<p align="center">
<a href="docs/images/blood-pit.jpg"><img src="docs/images/blood-pit.jpg" alt="The Blood Pit arena, with its tower under a stormy sky" width="49%"></a>
<a href="docs/images/blood-pit-gallery.jpg"><img src="docs/images/blood-pit-gallery.jpg" alt="A red-lit gallery in the Blood Pit, looking out at the tower" width="49%"></a><br><em>Blood Pit, an arena made in TrenchBroom.</em> <a href="../../releases/tag/bloodpit-1.0">Download the map</a></p>

Build an arena in TrenchBroom with the game's own textures and models, plus doors, lifts, teleporters, water, chests and bot paths. Players who don't have your map can download it when they join. The [map-making guide](tools/package/MAKING-MAPS.md) also comes with the installer.

## Report a bug

Open an issue with what happened and what you expected, where it happened (level and rough spot, or map and mode), whether you play modern or ALL ORIGINAL, and the newest log from `%APPDATA%\Battlespire Restored\logs`. A save near the spot helps a lot.

For everything that's fixed and new, see the [full release notes](../../releases/latest).

## Why

I wanted to play Battlespire, and fighting DOSBox for usable controls got old fast. Under the dated controls there's a really good game. Daggerfall got Daggerfall Unity, Redguard got its own port, and Battlespire was still stuck in DOSBox. So I started porting it to Godot. 

None of this would exist without the team at Bethesda Softworks who made Battlespire in 1997. The levels, the rules, the combat and the story are all their work. This project only tries to keep it playable.

## How it was made

Battlespire Restored is a full port of the game to the **Godot engine** (version 4.7). The original game's rules, creature AI and combat formulas were worked out from the 1997 program itself and rebuilt in Godot, so the game runs natively, with no DOSBox and no emulator. Your own copy of Battlespire supplies the levels, art, sound and music.

It was also built with help from AI. Claude wrote much of the code and documentation under my direction. I want to be upfront about that: this wasn't written by hand, line by line.

## Building from source

<details>
<summary>How to build the game and the installer</summary>

The game is a Godot 4.7.2 project in `game/`. `tools/bsre/` is the Python converter that reads your own install (Python 3.12 or later, with the packages in `tools/requirements.txt`). `tools/package_release.py` builds the Windows installer, and its build tools are fetched and checked by `tools/package/fetch_tools.py`.

```
python3 tools/package/fetch_tools.py godot-templates
python3 tools/package/fetch_tools.py python
python3 tools/package/fetch_tools.py innosetup
python3 tools/package_release.py --platform windows --godot <Godot_v4.7.2-stable_win64_console.exe> \
    --python-dir build/package-cache/python-3.12.10-embed-amd64 --game <your Battlespire install> \
    --no-private-terms
```

The build scans its own output against your install and refuses to finish if any game data slipped in.

</details>

## Code signing policy

Releases are not code-signed yet.

- **What gets built:** the installer and the game's own programs, by GitHub Actions, from this repository's `main` branch.
- **Committer, reviewer and approver:** [drudgewytch](https://github.com/drudgewytch). Changes from anyone else are reviewed before they're merged, and every release is approved by hand.
- **Privacy:** see [PRIVACY.md](PRIVACY.md).

## License

GNU General Public License, version 3 or later (`LICENSE`). Copyright (C) 2026 drudgewytch. The game data is not part of this project. The engine and bundled parts keep their own licenses (`tools/release/THIRD-PARTY-NOTICES.txt`, and the game's About screen).

## Credits

File-format knowledge comes from Ariscop's public-domain [battlespire-tools](https://github.com/Ariscop/battlespire-tools) and [UESP](https://en.uesp.net/wiki/Mod:Battlespire_File_Formats). This code is a fresh implementation.

- The original game: the team at Bethesda Softworks, 1997.
- Engine: [Godot](https://godotengine.org/) 4.7.
- The Godot logo is © 2017 Andrea Calabró, used under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- Screenshots show the original game's artwork, which belongs to its owners.
