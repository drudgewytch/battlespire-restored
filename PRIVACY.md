# Privacy

Battlespire Restored has no ads, analytics, accounts or automatic updates. It will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it.

Installing, converting your game data and playing single player need no connection.

## When the game uses the internet

It connects only when you do one of these:

| What you do | What happens |
|---|---|
| Open the server browser | It asks the server list (master.drudgewytch.net) for the current games, contacts each listed game for its details, and looks for games on your local network. |
| Host a multiplayer game | It asks the server list for a join code and keeps it active while you host. To stop this, set JOIN CODES to Original in the Options. |
| Turn on LIST GAMES and host | Your game appears in the public list: its name, map, mode, player count and **your IP address**. This is off until you turn it on, and the game warns you first. |
| Join with a code or an address | It connects you to that game. If a direct connection isn't possible, the game's traffic passes through the server list's relay. |
| Join a game on a map you don't have | The game asks you first. If you say yes, it downloads the map from that game's host. |

You can point the game at a different server list in the server browser.

## What others can see

- The server list sees your IP address when the game contacts it, as any website does.
- Games shown in the server browser can see your IP address, because your game contacts them.
- The host of a game you join, including a dedicated server, can also see your player name, your character and your chat. Each copy of the game also has a random ID, which lets a host recognize a returning player or keep a ban.
- Multiplayer traffic, including chat and a game's password, isn't encrypted. Don't use a password you use anywhere else.

## What the server list keeps

Listings and join codes are removed about 90 seconds after a game stops answering. The server keeps no record of visits, and its normal logs leave out players' IP addresses. If an address is banned for abuse, it's kept on a ban list.

Other people's dedicated servers are run by them, not by this project.

## On your PC

Your saves, characters, settings and logs stay in `%APPDATA%\Battlespire Restored` on Windows, `~/Library/Application Support/Battlespire Restored` on a Mac and `~/.local/share/Battlespire Restored` on Linux. Nothing is sent from there unless you send it, for example by attaching a log to a bug report. Look through a log before you share it: it could include file paths from your PC.

On Windows, uninstalling from Settings removes the game. It asks whether to remove the converted game data too, and leaves your saves and settings. Delete the folder above to remove those. On a Mac or Linux, delete the game and the folder above.

## Questions

Open an issue on this repository. For anything sensitive, use **Report a vulnerability** on the **Security** tab.
