extends Node
## A hosted game on the master server. A child of the host's session while it hosts: it
## registers the game, answers the master's one-time UDP challenge (the session's query socket hears it,
## server_query.gd) with an immediate heartbeat, then sends a heartbeat every 30 s (sooner, at most every 2 s, when the
## player count or the map changes). An expired entry (404) registers again; a session that is no longer hosting
## unregisters and the node goes. Nothing here carries player data: name, mode, map, counts, the password flag.

signal state_changed(state: String)

const MasterClient := preload("res://scripts/master_client.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const MapCatalogue := preload("res://scripts/map_catalogue.gd")
const NetSession := preload("res://scripts/net_session.gd")
const BotRoster := preload("res://scripts/bot_roster.gd")

const RETRY_S := 60.0
const SOON_S := 2.0

var session: Node = null
var client: Node = null
var address := ""                 # a dedicated server's public address (honoured by the master only from its own network)
var state := "off"                # off, registering, pending, listed, error:<code>
var entry_id := ""
var _secret := ""
var _every := 30.0
var _due := 0.0
var _soon := false
var _busy := false
var _last_sent := {}
var _code_sent := ""              # the join code the master knows this game by
var _codeless := false            # an older master: it refuses the join code's fields
var _early := ""                  # a challenge that came before the register call's answer (the master sends it first)
var log_line: Callable = Callable()   # dedicated: the log file


static func attach(s: Node, url: String, opts := {}) -> Node:
	var a: Node = (load("res://scripts/server_announcer.gd") as GDScript).new()
	a.name = "announcer"
	a.session = s
	a.client = MasterClient.new()
	a.client.base = url
	a.add_child(a.client)
	a.address = str(opts.get("address", ""))
	if opts.get("log") is Callable:
		a.log_line = opts["log"]
	s.add_child(a)
	return a


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	session.master_challenge.connect(_on_challenge)
	session.changed.connect(_on_changed)
	_register()


func _set_state(s: String) -> void:
	if s != state:
		state = s
		_log("master: " + s)
		state_changed.emit(s)


func _log(t: String) -> void:
	if log_line.is_valid():
		log_line.call(t)


## The game's public fields (the master checks each one).
func fields() -> Dictionary:
	var st: Dictionary = session.settings
	var mode := mode_of(st)
	# only the short map code goes out (Dm1, Cf2 ...): a browser shows its own catalogue's title for the map id
	var title := str(st.get("code", ""))
	var f := {"name": clean(str(st.get("name", "")), 32, "Battlespire"), "mode": mode,
		"map": clean_id(str(st.get("map", ""))), "map_title": clean(title, 40, ""),
		"players": clampi(BotRoster.humans(session), 0, 8),
		"max": clampi(mini(int(session.max_players), NetRules.MAX_PLAYERS), 1, 8),
		"password": str(session.password) != "", "started": bool(session.started_game) and not session.drop_in_open()}   # drop-in stays joinable
	# The bots, only when there are some (an older master refuses the field; the new one reads a missing one as 0).
	# Once after a count went out the 0 goes too, so the master doesn't keep listing bots that left.
	var bots := clampi(BotRoster.bots(session).size(), 0, 8)
	if bots > 0 or int(_last_sent.get("bots", 0)) > 0:
		f["bots"] = bots
	return f


static func mode_of(st: Dictionary) -> String:
	if str(st.get("letter", "")) == "C":
		return "ctf"
	match int(st.get("type", NetRules.Type.COOP)):
		NetRules.Type.DEATHMATCH:
			return "deathmatch"
		NetRules.Type.TEAM:
			return "team"
	return "coop"


## Printable, no control characters, at most `n` characters ("" -> `dflt`).
static func clean(s: String, n: int, dflt: String) -> String:
	var out := ""
	for c in s:
		if c.unicode_at(0) >= 32 and c.unicode_at(0) != 127:
			out += c
	out = out.strip_edges().left(n)
	return out if out != "" else dflt


static func clean_id(s: String) -> String:
	var out := ""
	for c in s:
		if c in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_:.-":
			out += c
	return out.left(48) if out != "" else "none"


## the game's join code and its secret, which list a game whose ports can't
## be reached from outside; players join it by the code (join_code.gd). {} without one, or with an older master.
func _code_fields() -> Dictionary:
	var jc: Node = session.get_node_or_null("join_code")
	if _codeless or jc == null or str(jc.get("role")) != "host" or str(jc.get("state")) != "ready":
		return {}
	return {"code": str(jc.code), "code_secret": str(jc.secret)}


## An older master's answer to the join code's fields: from now on without them.
func _refused_code(code: int, d: Variant) -> bool:
	if code == 400 and d is Dictionary and str(d.get("field", "")).begins_with("code") and not _codeless:
		_codeless = true
		return true
	return false


func _register() -> void:
	if not _hosting():
		return
	_busy = true
	_early = ""   # a new registration takes the next challenge
	_set_state("registering")
	var body := fields()
	body.merge({"proto": 1, "game": "battlespire-remastered", "version": NetSession.PROTOCOL, "port": int(session.port),
		"query_port": int(session.discovery_port), "dedicated": bool(session.dedicated),
		"data_version": clampi(int(session.identity.get("data_version", 0)), 0, 1000000)})
	if address != "":
		body["address"] = address
	_last_sent = fields()
	var jcf := _code_fields()
	body.merge(jcf)
	_code_sent = str(jcf.get("code", ""))
	client.call_api("register", body, func(code: int, d: Variant) -> void:
		_busy = false
		if _refused_code(code, d):
			_register()
			return
		if code == 200 and d is Dictionary and str(d.get("id", "")) != "":
			entry_id = str(d["id"])
			_secret = str(d.get("secret", ""))
			_every = clampf(float(d.get("heartbeat", 30)), 5.0, 120.0)
			_due = _wait_s(str(d.get("state", "")))
			_set_state("listed" if str(d.get("state", "")) == "listed" else "pending")
			if _early != "":
				var n := _early
				_early = ""
				_heartbeat(n)
		else:
			_due = RETRY_S
			_set_state("error:" + str((d as Dictionary).get("error", code)) if d is Dictionary else "error")
			entry_id = "")


func _on_changed() -> void:
	_soon = true


## The next heartbeat: soon while the master waits for the code's first greeting, else its own pace.
func _wait_s(st: String) -> float:
	return 4.0 if st != "listed" and _code_sent != "" else _every


var _challenged_ms := -CHALLENGE_MS
const CHALLENGE_MS := 2000


func _on_challenge(nonce: String) -> void:
	var now := Time.get_ticks_msec()
	if entry_id != "" and state in ["pending", "listed"] and not _busy:
		if now - _challenged_ms < CHALLENGE_MS:
			return   # strangers can send these too; they don't set the pace (the master asks again)
		_challenged_ms = now
		_heartbeat(nonce)
	elif (entry_id == "" or _busy) and _early == "":
		# answered as soon as the call under way comes back. The first one of a registration stands (the master's
		# comes at once); a later packet to the query port can't replace it
		_early = nonce.left(128)


func _heartbeat(nonce := "") -> void:
	if not _hosting():
		return
	_busy = true
	_soon = false
	var body := fields()
	_last_sent = body.duplicate()
	body.merge({"id": entry_id, "secret": _secret})
	if nonce != "":
		body["challenge"] = nonce
	var jcf := _code_fields()
	body.merge(jcf)
	_code_sent = str(jcf.get("code", ""))
	client.call_api("heartbeat", body, func(code: int, d: Variant) -> void:
		_busy = false
		_due = _every
		if _refused_code(code, d):
			_heartbeat(nonce)
			return
		if code == 200 and d is Dictionary:
			_due = _wait_s(str(d.get("state", "")))
		if code == 200 and d is Dictionary:
			_set_state("listed" if str(d.get("state", "")) == "listed" else "pending")
			if state == "pending" and _early != "":
				var n := _early
				_early = ""
				_heartbeat(n)
		elif code == 404:
			entry_id = ""
			_register()   # expired: again from the start (a new challenge)
		else:
			_set_state("error:" + str((d as Dictionary).get("error", code)) if d is Dictionary else "error"))


func _hosting() -> bool:
	return session != null and is_instance_valid(session) and session.is_host()


func _process(delta: float) -> void:
	if not _hosting():
		stop()
		return
	if _busy:
		return
	_due -= delta
	if entry_id == "":
		if _due <= 0.0:
			_register()
		return
	if _due <= 0.0 or str(_code_fields().get("code", "")) != _code_sent or (_soon and _every - _due >= SOON_S and fields() != _last_sent):
		_heartbeat()


## Unregister (best effort) and go.
func stop() -> void:
	if entry_id != "" and client != null:
		var c := client
		var body := {"id": entry_id, "secret": _secret}
		entry_id = ""
		# the request outlives this node: hand the client to the tree's root for the last call
		remove_child(c)
		get_tree().root.add_child(c)
		c.call_api("unregister", body, func(_code: int, _d: Variant) -> void: c.queue_free())
		client = null
	_set_state("off")
	set_process(false)
	queue_free()
