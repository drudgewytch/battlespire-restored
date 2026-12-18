extends "res://scripts/net_session.gd"
## Autoload "Net": the game's network session. Offline play is "host with no peers": `Net.active()` is false, and every
## network-only path (the lobby, the chat room, the chat bar, the start) checks it, so single player runs exactly as
## before. See net_session.gd for the session itself.
