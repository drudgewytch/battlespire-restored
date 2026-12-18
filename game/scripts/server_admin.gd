extends RefCounted
## (not original), a dedicated server's own care of its players (dedicated.gd runs both):
## - the idle timeout: in a deathmatch, team or flag game a player who doesn't turn, walk, attack, cast or chat for
##   `idle_ms` is warned, and removed WARN_MS later (it may join again). Never in co-op.
## - the command file: each line an operator writes to it is run once, and the file goes. Only who can write to the
##   server's folder can use it: nothing here listens on the network.

const NetRules := preload("res://scripts/net_rules.gd")
const NetCodec := preload("res://scripts/net_codec.gd")
const NetSession := preload("res://scripts/net_session.gd")
const BotRoster := preload("res://scripts/bot_roster.gd")

const IDLE_MINUTES := 3.0
const WARN_MS := 60000.0
const WARN_AT_S := [60, 30, 10]       # seconds left when it is told
const WARN_LINE := "You will be removed for inactivity in %d seconds. Move to stay."
const PUSHED_MS := 2000.0             # a blow's push carries the body: no step of its own this long after it
const STEP_M := 0.5
const SAY_MAX := 120
const HELP := "commands: players, kick <slot or name>, ban <slot or name>, next, say <text>"

var net: Node = null
var log_fn := Callable()
var next_fn := Callable()             # ends the running match ("" when it did, else why not)
var idle_ms := 0.0                    # 0: off
var warn_ms := WARN_MS                # tests shorten it
var command_path := ""
var clock := 0.0                      # ms
var _seen := {}                       # slot -> {pos, yaw, duck, at (last active), pushed, warned}


func _init(n: Node, log_to: Callable) -> void:
	net = n
	log_fn = log_to
	net.game_fast.connect(_on_fast)
	net.chat.connect(func(slot: int, _audience: int, _text: String) -> void: active(slot))


func tick(delta: float) -> void:
	clock += delta * 1000.0
	_idle_tick()


# --- idle ---------------------------------------------------------------------------------------------------------------

func active(slot: int) -> void:
	if _seen.has(slot):
		_seen[slot]["at"] = clock
		_seen[slot]["warned"] = 0


func _on_fast(slot: int, data: PackedByteArray) -> void:
	if idle_ms <= 0.0 or not _seen.has(slot):
		return
	var d := NetCodec.unpack(data)
	if d.is_empty() or int(d["t"]) != NetCodec.T.LOCAL_DATA or not NetCodec.pos_ok(d["pos"]):
		return
	var e: Dictionary = _seen[slot]
	var pose: int = NetCodec.pose(int(d["state"]))
	var yaw: int = NetCodec.yaw_code(float(d["yaw"]))
	var duck: bool = pose == NetCodec.Pose.DUCK
	var flat := Vector3(d["pos"].x, 0.0, d["pos"].z)   # the height: a lift's ride is no step
	if not e.has("pos"):
		e.merge({"pos": flat, "yaw": yaw, "duck": duck}, true)
		return
	if pose == NetCodec.Pose.KNOCK:
		e["pushed"] = clock
	var acted: bool = yaw != int(e["yaw"]) or pose in [NetCodec.Pose.SWING, NetCodec.Pose.CAST] or duck != bool(e["duck"])
	if clock - float(e["pushed"]) < PUSHED_MS:
		e["pos"] = flat
	elif flat.distance_to(e["pos"]) > STEP_M:
		e["pos"] = flat
		acted = true
	e["yaw"] = yaw
	e["duck"] = duck
	if acted:
		active(slot)


## People in play (alive, dead or in the room over play); one still loading or making its character starts anew.
func _counted(slot: int) -> bool:
	return not BotRoster.is_bot(net, slot) and net.slot_peer(slot) > 1 and int(net.players[slot].get("status", 0)) in [
		NetRules.St.READY, NetRules.St.DEAD, NetRules.St.CHATTING_GAME]


func _idle_tick() -> void:
	if idle_ms <= 0.0 or not net.is_host() or not net.level_live or int(net.settings.get("type", NetRules.Type.COOP)) == NetRules.Type.COOP:
		_seen.clear()
		return
	for s: int in _seen.keys():
		if not net.players.has(s) or not _counted(s) or int(_seen[s]["peer"]) != net.slot_peer(s):
			_seen.erase(s)
	for s: int in net.players.keys():
		if not _counted(s):
			continue
		if not _seen.has(s):
			_seen[s] = {"at": clock, "pushed": -PUSHED_MS, "warned": 0, "peer": net.slot_peer(s)}
			continue
		var e: Dictionary = _seen[s]
		var left: float = idle_ms + warn_ms - (clock - float(e["at"]))
		if left <= 0.0:
			_seen.erase(s)
			net.kick(s, "idle")
			continue
		var due := WARN_AT_S.filter(func(w: int) -> bool: return left <= w * 1000.0 * warn_ms / WARN_MS).size()
		if due > int(e["warned"]):
			e["warned"] = due
			net.tell(s, WARN_LINE % WARN_AT_S[due - 1])


# --- the command file -----------------------------------------------------------------------------------------------------

## Lines left from before this start name players of another run: they go unread.
func drop_old_commands() -> void:
	if command_path != "" and FileAccess.file_exists(command_path):
		DirAccess.remove_absolute(command_path)
		log_fn.call("the command file from before the start was removed unread")


func poll_commands() -> void:
	if command_path == "" or not FileAccess.file_exists(command_path):
		return
	var mine := command_path + ".run"   # taken whole first: a line written meanwhile makes a new file
	if FileAccess.file_exists(mine):
		DirAccess.remove_absolute(mine)
	if DirAccess.rename_absolute(command_path, mine) != OK:
		return   # still being written: the next look
	var b := FileAccess.get_file_as_bytes(mine)
	DirAccess.remove_absolute(mine)
	# Windows PowerShell's `>` writes UTF-16 with a mark
	var t := b.get_string_from_utf16() if b.size() >= 2 and b[0] == 0xFF and b[1] == 0xFE else b.get_string_from_utf8()
	for l: String in t.trim_prefix(char(0xFEFF)).split("\n"):
		var line := NetSession.plain(l).strip_edges()
		if line != "" and not line.begins_with("#"):
			log_fn.call("command \"%s\": %s" % [line, run(line)])


## One command; its answer for the log.
func run(line: String) -> String:
	var word := line.get_slice(" ", 0).to_lower()
	var rest := line.substr(word.length()).strip_edges()
	match word:
		"players":
			var out := []
			for s: int in net.players:
				if not BotRoster.is_bot(net, s) and net.slot_peer(s) > 1:
					out.append("%d %s (install key %s)" % [s, str(net.players[s].get("name", "")), net.slot_key(s)])
			return "nobody is here" if out.is_empty() else ", ".join(out)
		"kick", "ban":
			var r := find_player(rest)
			if r[0] < 0:
				return r[1]
			var who := str(net.players[r[0]].get("name", ""))
			if word == "ban":
				net.kick(r[0], "ban", true)
				return "%s was removed and banned" % who if net.bans != null and net.bans.banned(r[1]) \
					else "%s was removed but not banned: no install key, or the ban file can't be written" % who
			net.kick(r[0], "admin")
			return "%s was removed" % who
		"next":
			var why: String = next_fn.call() if next_fn.is_valid() else "not here"
			return "ending the match" if why == "" else why
		"say":
			if rest == "":
				return "say what?"
			net._notify("Server: " + rest.left(SAY_MAX))
			return "said"
	return HELP


## [slot, install key], or [-1, why not]: a slot number, a whole name, or the start of only one.
func find_player(who: String) -> Array:
	if who == "":
		return [-1, "who? give a slot or a name (players lists them)"]
	var people: Array = net.players.keys().filter(func(s: int) -> bool: return not BotRoster.is_bot(net, s) and net.slot_peer(s) > 1)
	if who.is_valid_int():
		if int(who) in people:
			return [int(who), net.slot_key(int(who))]
		return [-1, "no player in slot %s" % who]
	var name_of := func(s: int) -> String: return str(net.players[s].get("name", "")).strip_edges().to_lower()
	var hits := people.filter(func(s: int) -> bool: return name_of.call(s) == who.to_lower())
	if hits.is_empty():
		hits = people.filter(func(s: int) -> bool: return name_of.call(s).begins_with(who.to_lower()))
	if hits.size() == 1:
		return [hits[0], net.slot_key(hits[0])]
	return [-1, "no player called %s" % who if hits.is_empty() else "more than one player called %s: use the slot" % who]
