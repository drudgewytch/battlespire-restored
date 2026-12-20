<p align="center"><img src="docs/images/banner.jpg" alt="Battlespire Restored" width="100%"></p>

<p align="center"><strong>An unofficial fan restoration of An Elder Scrolls Legend: Battlespire</strong><br>The 1997 game, ported to Godot to run natively on Windows (and, as an experiment, on Mac and Linux), with online multiplayer, bots and a map kit.</p>

<p align="center"><a href="../../releases/latest"><img src="docs/images/install.svg" alt="Download for Windows" width="315"></a></p>

<p align="center"><strong>Alpha 0.12.1</strong> &nbsp;·&nbsp; Windows x64 &nbsp;·&nbsp; <a href="../../releases/tag/mac-linux-experimental-1">Mac and Linux (experimental)</a> &nbsp;·&nbsp; Requires Battlespire from GOG or Steam<br><br><img src="docs/images/godot.png" alt="" width="20" height="20" align="top"> Built with Godot</p>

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

### Windows

1. Install *An Elder Scrolls Legend: Battlespire* from GOG or Steam.
2. Download `BattlespireRestored-Setup-<version>.exe` from the [latest release](../../releases/latest).
3. Run it and point it at your Battlespire folder. It converts the game's data once, which takes 2 to 10 minutes.
4. Play from the Start menu or the desktop shortcut.

The installer isn't code-signed, so Windows may warn about it: choose "More info", then "Run anyway". Check the SHA-256 against the one on the release page if you like.

From 0.12.1 on, GitHub builds the installer from the source in this repository and signs a record of it. To check your download with the [GitHub CLI](https://cli.github.com):

```
gh attestation verify BattlespireRestored-Setup-<version>.exe --repo drudgewytch/battlespire-restored
```

<details>
<summary><strong>Mac and Linux (experimental)</strong></summary>
<br>

These are new and have not been tested as thoroughly as the Windows version. Get them from the [experimental release](../../releases/tag/mac-linux-experimental-1). You need your own copy of Battlespire here too, and the game sets it up the first time you start it.

<details>
<summary><strong>Mac</strong></summary>

You need an M1 or later, and macOS 13 or later.

1. Open the `.dmg` and drag Battlespire Restored onto Applications.
2. Open it from Applications. It isn't signed with an Apple certificate, so macOS blocks it the first time: press Done, then go to System Settings > Privacy & Security and press Open Anyway.
3. Drag GOG's Windows offline installer for Battlespire onto the window (you don't need a PC), or a Battlespire folder copied from one.
4. Press PLAY when it's done.

</details>

<details>
<summary><strong>Linux and Steam Deck</strong></summary>

You need a 64-bit Intel or AMD PC with Vulkan, running Ubuntu 22.04 or another distribution at least that new, or a Steam Deck.

1. Extract the `.tar.gz` somewhere you want to keep it. On a Steam Deck, do this in Desktop Mode.
2. Run `BattlespireRestored.x86_64`. If nothing happens, allow it to run as a program in its Properties.
3. Press SET UP if it finds your Steam copy. If not, drag GOG's Windows offline installer onto the window.
4. Press PLAY when it's done. The game is then in your applications menu.

</details>

</details>

> [!IMPORTANT]
> **This is an alpha.** I've played the campaign through from start to finish. Multiplayer has been playtested online. Every player and every character plays differently, though, so bug reports are very welcome, especially from the later levels.
>
> Keep a backup of your saves, since later versions may not load them. Saves, settings, logs and mods live in:
>
> - **Windows:** `%APPDATA%\Battlespire Restored`
> - **Mac:** `~/Library/Application Support/Battlespire Restored`
> - **Linux:** `~/.local/share/Battlespire Restored`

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
<a href="docs/images/blood-pit-gallery.jpg"><img src="docs/images/blood-pit-gallery.jpg" alt="A red-lit gallery in the Blood Pit, looking out at the tower" width="49%"></a><br><em>Blood Pit, an arena made in TrenchBroom.</em> <a href="../../releases/tag/bloodpit-dm-1.0">Download the map</a></p>

Build an arena in TrenchBroom with the game's own textures and models, plus doors, lifts, teleporters, water, chests and bot paths. Players who don't have your map can download it when they join. The [map-making guide](tools/package/MAKING-MAPS.md) also comes with the installer.

## Report a bug

Open an issue with what happened and what you expected, where it happened (level and rough spot, or map and mode), whether you play modern or ALL ORIGINAL, whether you're on Windows, Mac or Linux, and the newest log from the `logs` folder ([where it is](#install)). A save near the spot helps a lot.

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

The Mac and Linux versions are built by `tools/package_mac.py` (on a Mac) and `tools/package_linux.py` (on Linux). `.github/workflows/mac-build.yml` and `linux-build.yml` show every step.

The Windows build scans its own output against your install and refuses to finish if any game data slipped in.

</details>

## Code signing policy

Releases are not code-signed yet.

- **What gets built:** the Windows installer, the Mac and Linux versions and the game's own programs, by GitHub Actions, from this repository's `main` branch.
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
