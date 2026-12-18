extends Node
## A dedicated server. `--dedicated=<config.json>` (with --headless) hosts network games with no player of its own: the
## lobby runs itself from the config, the game starts once every joined player is Ready (and at least `min_players` are
## in), the tally closes by itself, and the next game in the rotation is hosted. It registers with the master server
## (when one is set), answers its challenge, and writes what happens to a log file. With `bots` a deathmatch or team
## game starts as soon as its level is live, the bots keep it at that many players (people first: a person who joins
## takes a bot's place), it plays on when people leave, and the rotation goes on.
##
## Config keys (JSON; paths relative to the config's folder; every key optional): name ("Battlespire server"), port
## (1370), query_port (port + 1), password (""), max_players (8, at most 8: the hidden host keeps slot 0, its people
## take 1-8), min_players (1), rotation ([{map, mode, points, monsters, time, point_limit, kill_limit}]; map = a map id
## ("orig:7", "mod:folder") or a LEVELS.TXT code ("Dm1"); mode = coop / deathmatch / team; defaults below), mode,
## points, monsters, time, point_limit, kill_limit (the rotation's defaults), tally_seconds (15), master (""),
## public_address (""), host_checks (true), ban_file ("bans.txt"), log_file ("dedicated.log"), lan_adverts (false),
## bots (0-8: keep the game at this many players with bots, people first; deathmatch and team only; a rotation entry
## may set its own), bot_skill ("AVERAGE"; NOVICE / AVERAGE / SKILLED / EXPERT / MASTER), drop_in (true when bots > 0:
## people join the running match), loopback (false; tests bind 127.0.0.1), stop_file (""; tests: the server ends when
## it appears), seconds (0 = forever; tests), serve_maps (true: a joiner without the current mod map downloads it from
## this server), idle_minutes (3: a player who does nothing that long in a deathmatch, team or flag game is warned and
## removed a minute later; 0 = never), command_file ("commands.txt": kick, ban, next, say, players; server_admin.gd),
## perf_log (false: the frame-time SPIKE / FRAMES lines in the log). The host's player exists only so the level runs
## (it is hidden, out of every creature's reach and sends nothing); the level, its creatures and the network rules are
## the host's as in any network game.

const NetRules := preload("res://scripts/net_rules.gd")
const NetSession := preload("res://scripts/net_session.gd")
const MapCatalogue := preload("res://scripts/map_catalogue.gd")
const CharacterMaker := preload("res://scripts/character_maker.gd")
const ServerAnnouncer := preload("res://scripts/server_announcer.gd")
const JoinCode := preload("res://scripts/join_code.gd")
const InstallKey := preload("res://scripts/install_key.gd")
const Settings := preload("res://scripts/settings.gd")
const HostChecks := preload("res://scripts/host_checks.gd")
const BotSkill := preload("res://scripts/bot_skill.gd")
const ServerAdmin := preload("res://scripts/server_admin.gd")
const FrameLog := preload("res://scripts/frame_log.gd")

const MODES := {"coop": NetRules.Type.COOP, "deathmatch": NetRules.Type.DEATHMATCH, "team": NetRules.Type.TEAM}

var app: Node = null
var cfg := {}
var dir := ""
var rotation: Array = []
var index := -1                    # the rotation entry being played
var games := 0                     # games hosted so far
var announcer: Node = null
var _log: FileAccess = null
var _clock := 0.0
var _next_at := -1.0               # host the next game at this clock (s)
var _empty_since := -1.0
var _done := false
var admin: RefCounted = null
var _poll_at := 0.0


## Read the config; "" when it is fine, else why not.
func load_config(path: String) -> String:
	var abs_path := path if path.is_absolute_path() else ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(abs_path):
		return "no config file at " + abs_path
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(abs_path))
	if not (d is Dictionary):
		return "the config is not a JSON object"
	cfg = d
	dir = abs_path.get_base_dir()
	rotation = []
	var rot: Variant = cfg.get("rotation", [])
	if rot is Array:
		for e: Variant in rot:
			if e is Dictionary:
				rotation.append(e)
	if rotation.is_empty():
		rotation = [{}]
	for e: Dictionary in rotation:
		if game_settings(e).is_empty():
			return "rotation entry %s: no such map here (%s)" % [str(rotation.find(e)), str(e.get("map", cfg.get("map", "")))]
	return ""


func _path(p: String) -> String:
	return p if p.is_absolute_path() else dir.path_join(p)


## A line holds no control characters (a player's name can't fake a line), and the log file turns over at log_max_bytes
## (4 MB) into one .1 file.
var log_max_bytes := 4 * 1024 * 1024
var _log_path := ""


func log_line(t: String) -> void:
	var line := "%s %s" % [Time.get_datetime_string_from_system(true, true), NetSession.plain(t)]
	print("DEDICATED ", line)
	if _log != null:
		_log.store_line(line)
		_log.flush()
		if _log.get_length() > log_max_bytes and _log_path != "":
			_log.close()
			DirAccess.remove_absolute(_log_path + ".1")
			DirAccess.rename_absolute(_log_path, _log_path + ".1")
			_log = FileAccess.open(_log_path, FileAccess.WRITE)


## Start serving (app.gd calls this instead of the front end).
func run(a: Node, path: String) -> int:
	app = a
	var why := load_config(path)
	var lf := _path(str(cfg.get("log_file", "dedicated.log"))) if why == "" else ""
	if lf != "":
		_log_path = lf
		_log = FileAccess.open(lf, FileAccess.READ_WRITE if FileAccess.file_exists(lf) else FileAccess.WRITE)
		if _log != null:
			_log.seek_end()
	if why != "":
		print("DEDICATED config error: ", why)
		return 2
	name = "dedicated"
	process_mode = Node.PROCESS_MODE_ALWAYS
	NetSession.loopback_only = bool(cfg.get("loopback", false))
	Net.dedicated = true
	Net.port = clampi(int(cfg.get("port", NetSession.GAME_PORT)), 1024, 65535)
	Net.discovery_port = clampi(int(cfg.get("query_port", Net.port + 1)), 1024, 65535)
	Net.max_players = clampi(int(cfg.get("max_players", NetRules.MAX_PLAYERS)), 1, NetRules.MAX_PLAYERS)   # 8
	Net.min_players = clampi(int(cfg.get("min_players", 1)), 1, Net.max_players)
	Net.answer_lan = bool(cfg.get("lan_adverts", false))
	Net.bans = InstallKey.BanList.new(_path(str(cfg.get("ban_file", "bans.txt"))))
	Net.host_checks_forced = 1 if bool(cfg.get("host_checks", true)) else 0
	Net.serve_maps = bool(cfg.get("serve_maps", true))   # map download: joiners without the mod map get it from here
	FrameLog.log_lines = perf_log()   # no SPIKE / FRAMES lines in the server's log unless asked
	Net.reset_profile()
	Net.profile["name"] = "Server"
	Net.ended.connect(_on_ended)
	Net.kicked.connect(func(slot: int, w: String, key: String) -> void: log_line("kicked slot %d (install key %s): %s" % [slot, key, w]))
	Net.message.connect(func(t: String) -> void: log_line("note: " + t))
	Net.started.connect(func(_s: int, _p: Dictionary) -> void:
		log_line("game started with %d player(s)" % Net.players.size())
		log_line(mem_line()))   # the last map's level is gone by now
	HostChecks.log_fn = log_line
	log_line("start: %s, port %d, query %d, max %d, %d map(s) in the rotation" % [str(cfg.get("name", "")), Net.port,
		Net.discovery_port, Net.max_players, rotation.size()])
	admin = ServerAdmin.new(Net, log_line)
	admin.idle_ms = idle_ms()
	admin.next_fn = end_match
	admin.command_path = _path(str(cfg.get("command_file", "commands.txt")))
	admin.drop_old_commands()
	app.add_child(self)
	host_next()
	return 0


## `idle_minutes` in ms (0 or less: off).
func idle_ms() -> float:
	return maxf(float(cfg.get("idle_minutes", ServerAdmin.IDLE_MINUTES)), 0.0) * 60000.0


## The `next` command: a deathmatch, team or flag match ends as at a limit (the scores, then the next map); any other
## running game just closes, and the rotation goes on. "" or why not.
func end_match() -> String:
	if not Net.started_game:
		return "no match is running"
	var lv: Node = app.get("current")
	var nf: Variant = lv.get("net_flow") if lv != null else null
	if nf is Node and nf.competitive():
		if not Net.level_live or nf.advancing:
			return "the match is already ending"
		nf.match_over("admin")
	else:
		Net.leave()
	return ""


## The rotation entry's game settings (multi_front.gd's `settings()` for a picked row), {} when the map is missing.
func game_settings(e: Dictionary) -> Dictionary:
	var want := str(e.get("map", cfg.get("map", "")))
	var mode := str(e.get("mode", cfg.get("mode", "deathmatch")))
	var type: int = MODES.get(mode, NetRules.Type.DEATHMATCH)
	var row := {}
	for r: Dictionary in MapCatalogue.for_type(type):
		if want == "" or str(r["id"]) == want or str(r.get("code", "")).to_lower() == want.to_lower():
			row = r
			break
	if row.is_empty():
		return {}
	var c_row := str(row.get("letter", "")) == "C"
	var num := func(k: String, dflt: int) -> int: return int(e.get(k, cfg.get(k, dflt)))
	var monsters := bool(e.get("monsters", cfg.get("monsters", true))) and not c_row   # 0x346A1
	var points: int = num.call("points", NetRules.DEFAULT_POINTS)
	if not NetRules.POINT_CHOICES.has(points):
		points = NetRules.DEFAULT_POINTS
	var lim := {"time": 0, "points": 0, "kills": 0}
	if NetRules.has_limits(type, str(row.get("letter", ""))):
		lim = {"time": NetRules.clamp_limit("time", num.call("time", 0), c_row) if num.call("time", 0) > 0 else 0,
			"points": NetRules.clamp_limit("points", num.call("point_limit", 0), c_row) if num.call("point_limit", 0) > 0 else 0,
			"kills": NetRules.clamp_limit("kills", num.call("kill_limit", 0), c_row) if num.call("kill_limit", 0) > 0 else 0}
	var game_name := ServerAnnouncer.clean(str(cfg.get("name", "Battlespire server")), NetRules.NAME_MAX, "Battlespire server")
	var s := NetRules.settings_block({"type": type, "play": int(row.get("play", 1)), "row": int(row.get("row", -1)),
		"monsters": monsters, "points": points, "time": lim["time"], "point_limit": lim["points"], "kill_limit": lim["kills"]})
	s["name"] = game_name
	s["original_time_limit"] = Settings.original_time_limit()
	s["original_spell_effects"] = Settings.original_spell_effects()   # the host's, for everyone (spells.gd game_rules)
	s["original_stealth_backstab"] = Settings.original_stealth_backstab()
	s["original_ctf"] = Settings.original_ctf()
	s["original_item_respawn"] = Settings.original_item_respawn()
	s["original_pvp_magic"] = Settings.original_pvp_magic()
	s["original_pvp_bows"] = Settings.original_pvp_bows()
	s["original_pvp_items"] = Settings.original_pvp_items()
	s["original_respawn_spot"] = Settings.original_respawn_spot()   # the host's, for everyone
	# Bots keep the game at `bots` players (people first); a bot server takes people mid-match
	var bots := configured_bots(e)
	s["bots"] = 0
	var skill := str(e.get("bot_skill", cfg.get("bot_skill", BotSkill.DEFAULT))).to_upper()
	s["bot_skill"] = skill if BotSkill.LEVELS.has(skill) else BotSkill.DEFAULT
	s["drop_in"] = bool(e.get("drop_in", cfg.get("drop_in", bots > 0)))
	s["friendly_fire"] = bool(e.get("friendly_fire", cfg.get("friendly_fire", true)))
	s["original_mp_join"] = Settings.original_mp_join()
	# Bots only in a game people can drop into (a closed game would start as a bots-only match nobody can join);
	# otherwise the server runs as one without bots
	s["bot_fill"] = bots if bots_off_reason(s) == "" else 0
	s["dedicated"] = true   # a client follows the server to its next map (app.gd)
	s["tally_s"] = tally_seconds()   # the players' tally counts down to the next match
	s["info"] = NetRules.info_string(game_name, str(row.get("code", "")), type, points, monsters)
	s["map"] = str(row.get("id", ""))
	s["hash"] = MapCatalogue.content_hash(row)
	s["file"] = str(row.get("file", ""))
	s["code"] = str(row.get("code", ""))
	s["letter"] = str(row.get("letter", "N"))
	s["title"] = MapCatalogue.label(row)   # map download: the joiner's offer names the map
	return s


## The rotation entry's `bots` (0-8: all 8 boxes may be bots; a person joining a room of 8 takes a bot's place,
## BotRoster.make_room). A player-hosted game keeps its 7 (the host is the 8th).
func configured_bots(e: Dictionary) -> int:
	return clampi(int(e.get("bots", cfg.get("bots", 0))), 0, NetRules.MAX_PLAYERS)


## Why a game with these settings runs without bots ("" = they play): bots need a deathmatch or team game that people
## can drop into.
static func bots_off_reason(s: Dictionary) -> String:
	if int(s.get("type", NetRules.Type.COOP)) == NetRules.Type.COOP:
		return "co-op has no bots"
	if not bool(s.get("drop_in", false)) or bool(s.get("original_mp_join", true)):
		return "joining closes at the start (drop_in off or the original MP join rule on)"
	return ""


## Host the next game in the rotation: the session, the master's list, the level with the hidden host player.
func host_next() -> void:
	_next_at = -1.0
	_empty_since = -1.0
	index = (index + 1) % rotation.size()
	var s := game_settings(rotation[index])
	var old: Node = app.get("current")
	if old != null and old.get("net_game") == true:
		old.set("net_game", false)   # the last map's level, freed by the swap below, must not close the next game's session
	var err: Error = Net.host_game(s, str(cfg.get("password", "")))
	if err != OK:
		log_line("cannot host on port %d (error %d); trying again in 10 s" % [Net.port, err])
		_next_at = _clock + 10.0
		index -= 1
		return
	games += 1
	log_line("hosting game %d: %s (%s)" % [games, str(s["code"]), str(s["info"])])
	if configured_bots(rotation[index]) > 0 and bots_off_reason(s) != "":
		log_line("bots are off for this game: " + bots_off_reason(s))
	var url := str(cfg.get("master", ""))
	if url != "":
		# a join code, kept from map to map; the list hands it to players
		if bool(cfg.get("join_code", true)) and str(cfg.get("public_address", "")) == "":
			var jc: Node = JoinCode.host(Net, url, true)
			if not jc.code_ready.is_connected(_on_join_code):
				jc.code_ready.connect(_on_join_code)
		announcer = ServerAnnouncer.attach(Net, url, {"address": str(cfg.get("public_address", "")),
			"log": log_line})
	var cls := CharacterMaker.new_class({"name": "Server", "sex": "M", "race": 0, "face": [1, 1, 1]})
	app.start_network_game(CharacterMaker.finalize(cls, {"equipment": [], "magic": []}, 1))


func _on_join_code(c: String) -> void:
	log_line("join code: %s (no port forwarding needed)" % c)


## The session ended (the tally's "End the game.", the last player gone): the next game shortly.
func _on_ended(reason: String) -> void:
	log_line("game over (%s)" % reason)
	if not _done:
		_next_at = _clock + 2.0


## app.gd: a network session ended. True = the dedicated server takes over (no front end).
func session_over(_reason: String) -> bool:
	return true


func _process(delta: float) -> void:
	_clock += delta
	if _done:
		return
	var stop := str(cfg.get("stop_file", ""))
	var secs := float(cfg.get("seconds", 0))
	if (stop != "" and FileAccess.file_exists(_path(stop))) or (secs > 0.0 and _clock > secs):
		finish()
		return
	if admin != null:
		admin.tick(delta)
		if _clock >= _poll_at:
			_poll_at = _clock + 1.0
			admin.poll_commands()
	if _next_at >= 0.0 and _clock >= _next_at:
		host_next()
		return
	# a running game nobody plays any more can't take new players (joins close at the start): end it. A bot game has
	# its bots in the table (not empty), so it plays on to its limits and the rotation
	if ends_when_empty(Net):
		if _empty_since < 0.0:
			_empty_since = _clock
		elif _clock - _empty_since > 5.0:
			log_line("everyone left: ending the game")
			_empty_since = -1.0
			Net.leave()
	else:
		_empty_since = -1.0


## A started game with no people and no bots in it (bots are `players` records). The `bot_fill` setting alone (e.g. in
## co-op, where bots never come) doesn't keep an empty game running.
static func ends_when_empty(net: Node) -> bool:
	return net.is_host() and net.started_game and net.players.is_empty()


## Stop serving: unregister, close the session, quit.
func finish() -> void:
	_done = true
	log_line("stopping")
	if announcer != null and is_instance_valid(announcer):
		announcer.stop()
	var jc: Node = Net.get_node_or_null("join_code")
	if jc != null:
		jc.sticky = false
	Net.leave()
	if _log != null:
		_log.close()
		_log = null
	var t := get_tree()
	for i in 20:
		await t.process_frame   # the unregister request goes out
	t.quit(0)


## The tally's own wait (net_flow.gd): how long a dedicated server leaves it up.
func tally_seconds() -> float:
	return clampf(float(cfg.get("tally_seconds", 15)), 1.0, 300.0)


## The frame-time SPIKE / FRAMES lines in the log (off unless the config asks).
func perf_log() -> bool:
	return bool(cfg.get("perf_log", false))


## The engine's object, node, orphan and memory counts, logged as each game is hosted, so what piles up per map change
## shows in the log.
func mem_line() -> String:
	var P := Performance
	var t := "mem: static %.1f MB, objects %d, nodes %d, orphan nodes %d, resources %d" % [
		OS.get_static_memory_usage() / 1048576.0, P.get_monitor(P.OBJECT_COUNT), P.get_monitor(P.OBJECT_NODE_COUNT),
		P.get_monitor(P.OBJECT_ORPHAN_NODE_COUNT), P.get_monitor(P.OBJECT_RESOURCE_COUNT)]
	t += ", physics 3D objects %d, nav maps %d, nav regions %d" % [P.get_monitor(P.PHYSICS_3D_ACTIVE_OBJECTS),
		P.get_monitor(P.NAVIGATION_ACTIVE_MAPS), P.get_monitor(P.NAVIGATION_REGION_COUNT)]
	if bool(cfg.get("mem_detail", false)):
		var by := {}
		_count_classes(get_tree().root, by)
		var keys := by.keys()
		keys.sort_custom(func(a: String, b: String) -> bool: return int(by[a]) > int(by[b]))
		var top := []
		for k: String in keys.slice(0, 12):
			top.append("%s %d" % [k, by[k]])
		t += " | tree: " + ", ".join(top)
		var orph := {}
		for oid: int in Node.get_orphan_node_ids():
			var o: Object = instance_from_id(oid)
			if o == null:
				continue
			var k := o.get_class() + ":" + str(o.get("name"))
			var sc: Script = o.get_script()
			if sc != null and sc.resource_path != "":
				k = sc.resource_path.get_file() + ":" + str(o.get("name"))
			if o is TextureRect and (o as TextureRect).texture != null:
				k += "[%s %s]" % [(o as TextureRect).texture.resource_path.get_file(), (o as TextureRect).texture.get_size()]
			elif o is Label:
				k += "[%s]" % (o as Label).text.left(20)
			elif o is Node2D:
				k += "[%d children]" % (o as Node).get_child_count()
			var par: Object = (o as Node).get_parent()
			if par != null:
				k += "<" + str(par.get("name"))
			orph[k] = int(orph.get(k, 0)) + 1
		t += " | orphans: " + str(orph)
	return t


func _count_classes(n: Node, by: Dictionary) -> void:
	var k := n.get_class()
	var sc: Script = n.get_script()
	if sc != null and sc.resource_path != "":
		k = sc.resource_path.get_file()
	by[k] = int(by.get(k, 0)) + 1
	for c in n.get_children(true):
		_count_classes(c, by)
