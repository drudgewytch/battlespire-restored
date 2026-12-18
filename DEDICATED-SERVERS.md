# Running a dedicated server

A dedicated server is the game itself, run with no window and no player of its own. It hosts games from a config file, starts each match when everyone who joined is ready, and moves on to the next map in its rotation. With bots switched on, a deathmatch or team server plays around the clock, and people who join take a bot's place.

You need your own copy of Battlespire on the server machine, converted the same way as for playing. Players also need their own copy to join.

## What you need

- **A machine that stays on.** Your own PC works, or a small rented server (Windows or Linux). A server needs no graphics card.
- **The converted game data,** made from your own copy of Battlespire.
- **No port forwarding.** With `master` set (see below), the server gets a join code, and players reach it through the server browser or the code, even behind a home router. On a rented server with a firewall, you can allow the game port (UDP 1370 by default) and the query port (the game port + 1) so players connect directly. Otherwise some are relayed through the master server, which adds a little delay.

## On Windows

1. Install Battlespire Restored as usual. The installer converts your copy of Battlespire.
2. Make a folder for the server, for example `C:\BattlespireServer`, and put a `config.json` in it (see below).
3. Start the server from a command prompt:

```
"%LOCALAPPDATA%\Programs\Battlespire Restored\BattlespireRestored.console.exe" --headless -- --dedicated=C:\BattlespireServer\config.json
```

The window shows the server's log. Close it, or press Ctrl+C, to stop the server.

If the server can't find your converted data (for example on a machine where you converted somewhere else), add `--data=<folder>` after the `--`, pointing at the folder that holds the converted data.

## On Linux

1. Get the Linux build of Godot 4.7.2 (`Godot_v4.7.2-stable_linux.x86_64` from godotengine.org) and this repository's `game` folder.
2. Convert your copy of Battlespire with the converter in `tools` (`python -m bsre.refresh <your Battlespire folder>`, run in `tools`), and copy the resulting `build` folder to the server.
3. Start the server:

```sh
./Godot_v4.7.2-stable_linux.x86_64 --headless --path /srv/battlespire/game -- \
    --data=/srv/battlespire/build --dedicated=/srv/battlespire/server1/config.json
```

To keep it running, give it a systemd service with `Restart=always`.

## Several servers on one machine

Give each server its own folder and `config.json`, and its own game port (the query port follows it).

## config.json

Every setting is optional. File paths are relative to the config's own folder. A deathmatch server with bots:

```json
{
  "name": "My Battlespire server",
  "port": 1370,
  "password": "",
  "max_players": 8,
  "rotation": [
    {"map": "Dm1", "mode": "deathmatch", "time": 15, "kill_limit": 25},
    {"map": "Dm2", "mode": "deathmatch"},
    {"map": "Cf1", "mode": "team", "point_limit": 10}
  ],
  "bots": 6,
  "bot_skill": "AVERAGE",
  "master": "https://master.drudgewytch.net"
}
```

A co-op server for friends:

```json
{
  "name": "Campaign with friends",
  "password": "pick-one",
  "min_players": 2,
  "rotation": [
    {"map": "Lv1", "mode": "coop", "monsters": true}
  ]
}
```

### The settings

| Setting | Default | What it does |
|---|---|---|
| `name` | Battlespire server | The name players see in the server browser. |
| `port` | 1370 | The game port (UDP). |
| `query_port` | game port + 1 | The port the server browser asks (UDP). |
| `password` | none | Players must type it to join. |
| `max_players` | 8 | How many people can play, up to 8. |
| `min_players` | 1 | How many must have joined before a match can start (ignored when bots are on). |
| `rotation` | the first deathmatch map | The maps to play in order, each with its own settings. When the last one ends, it starts again. |
| `mode`, `points`, `monsters`, `time`, `point_limit`, `kill_limit` | | Defaults for every map in the rotation. Each rotation entry can set its own. |
| `bots` | 0 | Keep deathmatch and team games at this many players with bots (0 to 8). People always come first: a person who joins takes a bot's place, and the bot comes back a minute after they leave. Co-op never has bots. |
| `bot_skill` | AVERAGE | NOVICE, AVERAGE, SKILLED, EXPERT or MASTER. |
| `drop_in` | on when bots are on | Lets people join a match that has already started. |
| `tally_seconds` | 15 | How long the scores show between maps. |
| `master` | none | The master server to list on. Use `https://master.drudgewytch.net` to appear in the game's server browser. It also gives the server a join code, written in its log, so nobody has to forward ports. Set a `password` to keep it to friends. Without `master`, players can only join by address, which needs both ports open. |
| `join_code` | on | Get a join code from the master server. It stays the same from map to map while the server runs. |
| `public_address` | none | Only needed when a master server runs on the same machine as this server. |
| `host_checks` | on | Catches players reporting impossible movement, reach or damage, logs it, and removes a player after five in a minute. |
| `ban_file` | bans.txt | Players to keep out, one per line (lines starting with `#` are notes). The server reads it again when it changes. |
| `idle_minutes` | 3 | In deathmatch, team and flag games, a player who doesn't turn, walk, attack, cast or chat for this long gets a warning, and is removed a minute later. They can join again. 0 turns it off. Co-op never removes idle players. |
| `command_file` | commands.txt | The file you write commands to while the server runs (see Commands below). |
| `log_file` | dedicated.log | Where the server writes what happens. |
| `lan_adverts` | off | Also show the server in the LAN list of players on the same network. |
| `serve_maps` | on | Players who don't have the current custom map can download it from the server. |
| `perf_log` | off | Adds frame-time lines (SPIKE and FRAMES) to the server's output, for measuring a slow match. |
| `mem_detail` | off | Adds the most common node types and any nodes left outside the scene tree to the memory line logged as each game starts, for tracking down memory growth. |

### Maps and modes

- `map` is a map's code, as shown in the game's map list (for example `Dm1`, `Cf1` or `Lv1`), or `mod:<folder>` for a custom map in the server's `mods/maps` folder (see Custom maps below).
- `mode` is `coop`, `deathmatch` or `team`. Capture the Flag maps (`Cf...`) play as `team`, always without monsters, as in the original.
- `time`, `point_limit` and `kill_limit` are the match limits (0 means no limit). Values outside the original game's ranges are brought back into range.
- Without bots, joining closes when a match starts, as in the original. When everyone has left, the server ends the match and moves to the next map, so it never sits closed and empty.

## Commands

While the server runs, write a command to `commands.txt` in the server's folder. The server looks for the file every second, runs each line, removes the file, and writes the answer to its log. On Linux, for example:

```sh
echo "players" >> commands.txt
echo "kick 3" >> commands.txt
```

| Command | What it does |
|---|---|
| `players` | Lists the people on the server, with their slot numbers and install keys. |
| `kick <slot or name>` | Removes a player. They can join again. |
| `ban <slot or name>` | Removes a player and adds them to the ban file. |
| `next` | Ends the match and moves on to the next map. |
| `say <text>` | Shows a message to everyone. |

For a name, the first letters are enough if only one player matches. Nobody can send commands over the network, only from the server machine itself.

## Banning a player

The `ban` command is the quickest way. You can also edit the ban file yourself: each player's install has an anonymous key, which the server's log names whenever it removes someone. Add the key on its own line and that player can't join again. Delete the line to let them back in. The server picks up the change by itself.

## Custom maps

Put the map's folder in the server's `mods/maps` folder (on Windows `%APPDATA%\Battlespire Restored\mods\maps`, on Linux `~/.local/share/Battlespire Restored/mods/maps`), and add it to the rotation as `mod:<folder>`. Players who don't have it are offered a download when they join, checked against their own copy of Battlespire.

## Troubleshooting

| Problem | Try this |
|---|---|
| The server stops at once with "no such map here" | Check the map code in `rotation`, and that the server can find the converted data (`--data=`). |
| Nobody can join | Set `master`, and have players use the server browser or the join code in the log. Joining by address instead needs both UDP ports open. |
| It isn't in the server browser | Set `master`, and look for `join code:` and `master: listed` in the log. If the log says join codes don't work on this network, turn off any VPN. |
| Players are removed for cheating when they aren't | Look at `dedicated.log`. If it keeps happening on a bad connection, set `host_checks` to `false` and let us know. |
| The log says a player is "unhurt" | Many landed hits never lowered that player's health, which may be a cheat. Nobody is removed for it: watch them, then kick or ban if you agree. |
