Battlespire Restored {version}
==============================

Battlespire Restored is an unofficial fan project. It needs your own copy of An Elder Scrolls Legend:
Battlespire (GOG or Steam) and contains no data from it. Not affiliated with or endorsed by Bethesda
Softworks or ZeniMax Media. The Elder Scrolls and Battlespire are trademarks of ZeniMax Media Inc.

What you need
-------------
- Windows 10 or 11, 64-bit, with a graphics card that supports Vulkan.
- An installed copy of Battlespire (GOG or Steam). Its files are converted once, on this machine, which takes
  2 to 10 minutes. Nothing from the original game is in this download.
- About 1 GB of free space for the converted files.

Starting
--------
Run the installer. It finds your Battlespire install (or lets you pick its folder), checks it, and converts it
right after installing. Then start the game from the Start menu or the desktop shortcut. If the game ever says
it needs your Battlespire set up, run the installer again.

BattlespireRestored.console.exe is the same game with a console window that shows the log. It can help when
you report a problem.

Where your files go
-------------------
Settings, saves, characters, logs, mods and the converted data live in your user folder:
  %APPDATA%\Battlespire Restored
Deleting the game folder never removes them. The uninstaller keeps them too. It only offers to remove the
converted data (about 0.7 GB), never your settings, saves, characters, mods or logs.

Updating
--------
Run the new installer. If an update needs your Battlespire converted again, its installer does it.

Making your own maps
--------------------
You can build your own levels and arenas with the free TrenchBroom editor and share them. MAKING-MAPS.txt,
next to this file, walks you through it step by step.

Windows SmartScreen
-------------------
The game is not code-signed yet, so Windows may say it "protected your PC". Choose "More info", then
"Run anyway". Only do this for a copy you downloaded from the project's own page.

What is inside
--------------
BattlespireRestored.exe, .console.exe, .pck   the game (Godot Engine)
converter\python\                             the official embedded Python from python.org, with Pillow and numpy
converter\app\                                the converter that reads your install, and the map-making tools
MAKING-MAPS.txt                               how to make and share your own maps
THIRD-PARTY-NOTICES.txt                       the licenses of the engine and libraries included
