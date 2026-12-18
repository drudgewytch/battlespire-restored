extends Node
## Made by the level with the other network nodes in a co-op game whose host plays the modern rules (CO-OP = MODERN,
## `story`); the original's cut-down co-op (CO-OP = ORIGINAL: talk refused 0x5852D / 0x58056, talkers removed at load
## 0x246C2 / 0x25456 / 0x25A5C, saves refused 0x2EF77, every marker spawns 0x2636C, the last level's beam ends the game
## 0x4AC4B) never makes one.
##
## One message, COOP 90: [90, slot, kind, ...] (the host overwrites a client's slot and relays as the kind says):
## - talk locks (the host's): "ask" key -> "grant" / "busy" holder; "begin" / "end" key to everyone. A talker is one
##   key: "c<net id>" a creature, "o<object id>" a talking object or flat.
## - watched lines: "line" key code index replies ended head, "reply" key row: a teammate within EARSHOT units of
##   the speaker follows it as CO-OP TALKS says: subtitles and the creature's voice from its place (coop_subtitles.gd),
##   or the conversation screen in watch mode (read-only, in a corner, the voice and the head), or not at all.
## - "outcome" key what name: what the talk brought (an item given, the creature hostile or an ally): a message line.
## - talk flags (host-owned shared state, as the doors): "flag" kind talker hash value; "flags" a full snapshot (every
##   start, every resync). The flags each player's own conversation rebuilds (item rules, sex) are never sent.
## - "act" key action: a conversation action on a creature runs on the host (a client's speaker is a mirror); a
##   talking object's KILL / TELEPORT runs on every machine.
## - "invite" key: a waiting talker (0x487BA) on the host starts its conversation with a client's player.
## - "menu" on / "pause" on: the world stops while every player is in a menu (CO-OP PAUSE, the host's).
## - "ending" kind record: a session ending (the final rule, an ENDFRAME, the scripted failure) plays everywhere.
## - saves: "save_ask" / "save_rec" (the party's records for the host's save), "load" / "rec" (coop_save.gd).

const NetCodec := preload("res://scripts/net_codec.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const Settings := preload("res://scripts/settings.gd")
const TalkFlags := preload("res://scripts/talk_flags.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const DialogueActions := preload("res://scripts/dialogue_actions.gd")
const DialogueScript := preload("res://scripts/dialogue.gd")
const ConversationScreen := preload("res://scripts/conversation_screen.gd")
const CoopSave := preload("res://scripts/coop_save.gd")
const CoopSubtitles := preload("res://scripts/coop_subtitles.gd")
const MagicItems := preload("res://scripts/magic_items.gd")
const T := NetCodec.T

const EARSHOT := 1024.0          # units (10.24 m) from the speaker within which a teammate watches
const EARSHOT_LEAVE := 1536.0    # the watch closes past this (hysteresis)
const HEALTH_STEP := 0.35        # +35% creature health per extra player present
const RESCALE_MS := 1000.0       # new creatures (summons, scripts) are scaled within a second
const SAVE_WAIT_MS := 2000.0     # the host waits this long for the party's records
const ASK_MS := 3000             # a talk ask the host never answered is dropped after this
const CHUNK := 48000             # bytes of a record per message (the session's 64 KB cap)
const HOST_ONLY := "Only the host can save or load a co-op game."
const NOT_COOP_MAP := "That save's level isn't a co-op map."
const HOST_KW := ["MONSTERATTACK", "MONSTERSEEK", "MONSTERWANDER", "MONSTERFLEE", "MONSTERWAIT", "MONSTERRALLY",
	"PCTEAM", "SUMMON", "COMMANDALL", "COMMAND"]
const REMOVE_KW := ["KILL", "KILLNOW", "TELEPORT"]

var level: Node = null
var net: Node = null
var world: Node = null
var shared: Node = null
var started := false
var applying := false            # a message from the network is being applied: nothing is sent back
var _talked := {}               # host: slot -> {talker key -> when it last held it}: whose conversation actions count
var _script_acts := {}          # host: every action the loaded scripts have (upper case)
const TALK_GRACE_MS := 10000
var locks := {}                  # talker key -> the slot talking to it (every machine's copy; the host decides)
var my_key := ""                 # the talker the own player talks to ("" none)
var pending := {}                # client: {key, node} asked for
var watch: CanvasLayer = null    # the watch-mode conversation screen
var watching := {}               # {slot, key, pos}
var subs: CanvasLayer = null     # coop_subtitles.gd (CO-OP TALKS = SUBTITLES)
var _noticed := {}               # slot -> {key, at}: the conversation of theirs this player has seen or been told of
var _later := {}                 # slot -> [key, line]: told once the own conversation, which covers the lines, closes
const NOTICE_MS := 2500          # one player's notices at most this often (a closed talk has a 3 s cooldown anyway)
var _captions := {}              # slot -> the message rows of their last pick
var _offered := {}               # slot -> {key, code, replies}: the line their conversation shows, watched or not
const CAPTION_ROWS := 3
var menus := {}                  # host: slot -> in a menu
var paused_all := false
var factor := 1.0                # the creature health factor now (host)
var sent: Array = []             # tests: every COOP message this machine sent
var _menu_was := false
var _rescale_ms := 0.0
var claimed := ""              # the saved character this player asked the host for (its record is taken once)
var save_wait := {}             # host: token -> {slot: [parts]}
var save_token := 0
var rec_parts := {}             # client: parts of the own record from the host
var drec_parts := {}            # client: parts of a drop-in's saved record
var keys := {}                   # host: slot -> its character key (coop_save.gd char_key)


# --- the rules (static) ----------------------------------------------------------------------------------------------

## A co-op game on the modern rules (the host's CO-OP; a session made without it reads this machine's setting).
static func story(s: Dictionary) -> bool:
	return int(s.get("type", NetRules.Type.COOP)) == NetRules.Type.COOP \
		and not bool(s.get("original_coop", Settings.original_coop()))


## The Net autoload is in a modern co-op game now.
static func story_now() -> bool:
	var ml := Engine.get_main_loop() as SceneTree
	var n: Node = ml.root.get_node_or_null("Net") if ml != null else null
	return n != null and n.active() and story(n.settings)


## The spawn chance with `n` players present at the level's start: the level's own (LEVELS.TXT's last column) for one,
## halfway to 100 for two, three quarters of the way for three, 100 (the original's network rule, 0x2636C) from four.
static func spawn_chance(level_chance: int, n: int) -> int:
	if n <= 1:
		return level_chance
	if n >= 4:
		return 100
	var t := 0.5 + 0.25 * float(n - 2)
	return int(round(float(level_chance) + (100.0 - float(level_chance)) * t))


## Creature health with `n` players present.
static func health_factor(n: int) -> float:
	return 1.0 + HEALTH_STEP * float(maxi(n - 1, 0))


## The new maximum and current health for a creature of base maximum `base` going from `old_max` to factor `f` (current
## health in proportion, never killed by it).
static func rescaled(base: int, old_max: int, cur: int, f: float) -> Array:
	var new_max := maxi(int(round(float(base) * f)), 1)
	if old_max <= 0 or cur <= 0:
		return [new_max, cur]
	return [new_max, maxi(int(round(float(cur) * float(new_max) / float(old_max))), 1)]


# --- setup -----------------------------------------------------------------------------------------------------------

func setup(lv: Node, session: Node, nw: Node, ns: Node) -> void:
	level = lv
	net = session
	world = nw
	shared = ns
	name = "net_coop"
	add_to_group("net_coop")
	process_mode = Node.PROCESS_MODE_ALWAYS
	lv.set("net_coop", self)
	net.game.connect(_on_game)
	net.changed.connect(_on_table)
	TalkFlags.session().listener = _on_flag
	var conv: Node = lv.get("conversation")
	if conv != null:
		conv.line_shown.connect(_on_line_shown)
		conv.reply_picked.connect(_on_reply_picked)
		conv.closed.connect(_on_closed)
		conv.action_router = route
		conv.item_given = _on_item_given
	var p: Node = lv.get("player")
	if p != null:
		p.hurt.connect(_on_hurt)
	var ls: Node = lv.get("level_scripts")
	if ls != null:
		ls.set("story", true)


func _exit_tree() -> void:
	var tf: RefCounted = TalkFlags.session()
	if tf.listener.is_valid() and tf.listener.get_object() == self:
		tf.listener = Callable()


func begin() -> void:
	started = true
	if is_host():
		send([T.COOP, 0, "flags", flag_state()])
		_rescale()
	CoopSave.apply_pending(self)   # a loaded co-op save's record for this player
	var p: Node = own_player()
	if p != null and not is_host():
		send([T.COOP, my_slot(), "key", CoopSave.char_key(p.stats)])
	if CoopSave.my_claim != "":   # a saved character picked (or found by this PC) at the join
		if is_host():
			CoopSave.claim(self, my_slot(), CoopSave.my_claim)
		else:
			claimed = CoopSave.my_claim
			send([T.COOP, my_slot(), "claim", CoopSave.my_claim])
		CoopSave.my_claim = ""


func is_host() -> bool:
	return net != null and net.is_host()


func my_slot() -> int:
	return int(net.my_slot) if net != null else 0


func own_player() -> Node:
	return level.get("player") if level != null else null


func player_name(slot: int) -> String:
	return str(net.players.get(slot, {}).get("name", "")) if net != null else ""


func send(msg: Array, to_slot := -1) -> void:
	sent.append(msg)
	net.send_game(msg, to_slot)


func _say(t: String) -> void:
	var p: Node = own_player()
	if p != null and p.has_signal("message"):
		p.message.emit(t)


# --- talkers --------------------------------------------------------------------------------------------------------

## The talker's key on every machine ("" for one the network doesn't know: talked to locally).
func key_of(n: Node) -> String:
	if n == null or not is_instance_valid(n):
		return ""
	if n.has_method("creature_type"):
		return "c%d" % int(n.net_id) if int(n.get("net_id") if n.get("net_id") != null else 0) > 0 else ""
	var sp: Variant = n.get("spawn")
	if sp is Dictionary and (sp as Dictionary).has("id"):
		return "o%d" % int(sp["id"])
	return ""


func node_of(key: String) -> Node:
	if key.length() < 2 or not key.substr(1).is_valid_int():
		return null
	var id := int(key.substr(1))
	if key[0] == "c":
		var m: Node = world.creatures.get(id) if world != null else null
		return m if m != null and is_instance_valid(m) else null
	if level != null and level.has_method("_talkers"):
		for t: Node in level._talkers():
			if int(t.spawn.get("id", -1)) == id:
				return t
	return null


## The own player's use on a talker (player.gd use_target, after its range checks): the host's lock first.
func request_talk(target: Node, by: Node) -> bool:
	var conv: Node = level.get("conversation")
	if conv == null:
		return false
	var key := key_of(target)
	if key == "":
		return conv.start(target, by)
	var holder := int(locks.get(key, -1))
	if holder >= 0 and holder != my_slot():
		_say(NetRules.text("coop_busy", "%s is already talking to them.") % player_name(holder))
		return false
	if not pending.is_empty() and Time.get_ticks_msec() - int(pending.get("at", 0)) > ASK_MS:
		pending = {}   # the host never answered
	if not conv.can_start(by) or not pending.is_empty():
		return false
	if is_host():
		locks[key] = my_slot()
		send([T.COOP, my_slot(), "begin", key])
		return _open(target, by, key)
	pending = {"key": key, "node": target, "at": Time.get_ticks_msec()}
	send([T.COOP, my_slot(), "ask", key])
	return true


func _open(target: Node, by: Node, key: String) -> bool:
	var conv: Node = level.get("conversation")
	_end_watch()
	my_key = key
	var ok: bool = conv.start(target, by)
	if not conv.visible:
		_release(key)   # nothing opened (no script, a narration line): the talker is free again
		my_key = ""
	return ok


func _release(key: String) -> void:
	if key == "":
		return
	if int(locks.get(key, -1)) == my_slot():
		locks.erase(key)
	send([T.COOP, my_slot(), "end", key])


func _on_closed(_code: String) -> void:
	var k := my_key
	my_key = ""
	_release(k)
	_say_later()


## A waiting talker (monster_ai.gd _maybe_talk, 0x487BA) asks `who` (the host's own player or a figure). True when
## it went ahead (the creature is then marked as having talked).
func invite(m: Node, who: Node) -> bool:
	var key := key_of(m)
	if key == "" or locks.has(key):
		return false
	if who == own_player():
		var conv: Node = level.get("conversation")
		if conv == null or not conv.can_start(who):
			return false
		locks[key] = my_slot()
		send([T.COOP, my_slot(), "begin", key])
		_open(m, who, key)
		return true
	if not who.is_in_group("net_remote"):
		return false
	var slot := int(who.slot)
	locks[key] = slot
	_note_talk(slot, key)
	send([T.COOP, slot, "begin", key])
	send([T.COOP, slot, "invite", key], slot)
	return true


## The speaker is hit: the conversation ends (it can be started again).
func _on_hurt(n: int, _by: Node) -> void:
	var conv: Node = level.get("conversation")
	if n > 0 and conv != null and conv.visible:
		conv.close()


## A creature someone talks to stands still (monster.gd _talk_held), so one player could hold it in
## conversation while another killed it. On the host, an attack on it (hit or miss) or its death ends the conversation,
## whoever holds it, and the creature acts again.
func creature_struck(m: Node) -> void:
	if not is_host() or applying or locks.is_empty():
		return
	var key := key_of(m)
	var slot := int(locks.get(key, -1))
	if slot < 0:
		return
	locks.erase(key)
	_note_talk(slot, key)
	if slot == my_slot():
		_cut(key)
	else:
		send([T.COOP, slot, "cut", key], slot)
		send([T.COOP, slot, "end", key])


## The own conversation with `key` is over: the creature was attacked.
func _cut(key: String) -> void:
	if str(pending.get("key", "")) == key:
		pending = {}
	var conv: Node = level.get("conversation")
	if my_key != key or conv == null or not conv.visible:
		return
	var who: Variant = conv.speaker.get("creature") if conv.speaker != null and is_instance_valid(conv.speaker) else null
	conv.close()
	_say(NetRules.text("coop_cut", "%s is attacked and stops talking.") % (str(who.get("name", "The creature")) if who is Dictionary else "The creature"))


# --- watched lines --------------------------------------------------------------------------------------------------

func _on_line_shown(code: String, index: int, replies: Array, ended: bool) -> void:
	if my_key == "":
		return
	var conv: Node = level.get("conversation")
	var at: Vector3 = (own_player() as Node3D).global_position if own_player() != null else Vector3.ZERO
	send([T.COOP, my_slot(), "line", my_key, code, index, replies, ended, str(conv.get("_head")), at])


func _on_reply_picked(index: int) -> void:
	if my_key != "":
		send([T.COOP, my_slot(), "reply", my_key, index])


func _watch_screen() -> CanvasLayer:
	if watch == null:
		var conv: Node = level.get("conversation")
		watch = ConversationScreen.new()
		watch.watch = true
		watch.name = "conversation_watch"
		level.add_child(watch)
		if conv != null:
			watch.engine = conv.engine   # read only: the scripts
			watch.clip_names = conv.clip_names
			watch.creature_codes = conv.creature_codes
	return watch


func subtitles() -> CanvasLayer:
	if subs == null:
		subs = CoopSubtitles.new()
		subs.name = "coop_subtitles"
		subs.coop = self
		level.add_child(subs)
	return subs


## What came of the own conversation, for the others: the creature turns on the party or joins it.
func _tell_turn(kw: String, action: String) -> void:
	if my_key == "":
		return
	var state := -1
	match kw:
		"MONSTERATTACK", "MONSTERSEEK":
			state = 8
		"PCATTACK":
			state = -1 if Settings.original_talk_data() else 8
		"COMMAND":
			var p := DialogueActions.params(action)
			state = int(p[1]) if p.size() >= 2 else (int(p[0]) if p.size() == 1 and p[0].is_valid_int() and not Settings.original_talk_data() else -1)
	if state == 8:
		send([T.COOP, my_slot(), "outcome", my_key, "hostile", ""])
	elif kw == "PCTEAM":
		send([T.COOP, my_slot(), "outcome", my_key, "ally", ""])


func _on_item_given(it: Dictionary) -> void:
	if my_key != "":
		send([T.COOP, my_slot(), "outcome", my_key, "item", MagicItems.display_name(it) if MagicItems.is_magic(it) else str(it.get("name", ""))])


## A message line for everyone in the level, near or far (the talk itself is followed within earshot only).
func _on_outcome(slot: int, a: Array) -> void:
	var o: Dictionary = _offered.get(slot, {})
	var msgs: Node = level.get("messages")
	if a.size() < 6 or slot == my_slot() or str(o.get("key", "")) != str(a[3]) or msgs == null or Settings.coop_talks() == "off":
		return
	var who: String = subtitles().name_of(str(o["code"]), str(o.get("head", "")))
	if who == "":
		who = NetRules.text("coop_someone", "Someone")
	match str(a[4]):
		"hostile":
			_say(NetRules.text("coop_hostile", "%s turns hostile.") % who)
		"ally":
			_say(NetRules.text("coop_ally", "%s joins your side.") % who)
		"item":
			var what := str(a[5]).replace("\n", " ").strip_edges().left(60)
			if what != "":
				# a hair off white: the name gold, the rest white, as the picks
				msgs.show_message(NetRules.text("coop_given", "%s receives %s.") % [player_name(slot), what], Color(0.999, 1, 1), player_name(slot).length())


## Within earshot of `slot`'s player (its figure here; `at` until its first snapshot).
func in_earshot(slot: int, at: Vector3, limit := EARSHOT) -> bool:
	var p: Node3D = own_player()
	if p == null or (p.get("dead") == true):
		return false
	var f: Node3D = world.figures.get(slot) if world != null else null
	var pos: Vector3 = f.global_position if f != null and is_instance_valid(f) and f.visible else at
	var iz: Node = level.get("interiors")
	if f != null and is_instance_valid(f) and iz != null and str(f.get("zone")) != str(iz.zone):
		return false
	return MonsterMath.dist3d(p.global_position, pos) <= limit


func _on_line(slot: int, a: Array) -> void:
	if a.size() < 10 or slot == my_slot():
		return
	_offered[slot] = {"key": str(a[3]), "code": str(a[4]), "head": str(a[8]), "replies": (a[6] as Array).duplicate() if a[6] is Array and not bool(a[7]) else []}
	var conv: Node = level.get("conversation")
	var own: bool = conv != null and conv.visible   # in a conversation of its own
	var mode := Settings.coop_talks()
	if mode == "off":
		return
	if mode == "subtitles":
		subtitles().line(slot, str(a[3]), str(a[4]), int(a[5]), str(a[8]), NetCodec.vec(a[9]), bool(a[7]))
		subs.tick(0.0)
		if subs.current == slot and not own:
			_noticed[slot] = {"key": str(a[3]), "at": Time.get_ticks_msec()}
		elif not bool(a[7]) and in_earshot(slot, NetCodec.vec(a[9])):
			_notice(slot, str(a[3]), str(a[4]), own)
		return
	if own or (not watching.is_empty() and int(watching["slot"]) != slot):
		if not bool(a[7]) and in_earshot(slot, NetCodec.vec(a[9])):
			_notice(slot, str(a[3]), str(a[4]), own)
		return
	if watching.is_empty() and not in_earshot(slot, NetCodec.vec(a[9])):
		return
	_noticed[slot] = {"key": str(a[3]), "at": Time.get_ticks_msec()}
	if watching.is_empty() and watch != null:
		watch.close()   # another conversation: the last one's copy doesn't linger
	watching = {"slot": slot, "key": str(a[3]), "pos": NetCodec.vec(a[9])}
	_watch_screen().watch_line(str(a[4]), int(a[5]), a[6] if a[6] is Array else [], bool(a[7]), str(a[8]))


## One panel at a time, so a teammate's conversation within earshot that this player isn't seeing (they
## watch another, or are in their own) gets a message line, once: who is talking, and to whom.
func _notice(slot: int, key: String, code: String, own: bool) -> void:
	var was: Dictionary = _noticed.get(slot, {})
	var now := Time.get_ticks_msec()
	if str(was.get("key", "")) == key or now - int(was.get("at", -NOTICE_MS)) < NOTICE_MS:
		return
	_noticed[slot] = {"key": key, "at": now}
	var conv: Node = level.get("conversation")
	var script: Variant = conv.engine.scripts.get(code, {}) if conv != null and conv.engine != null else {}
	var whom := str((script as Dictionary).get("name", "")).strip_edges() if script is Dictionary else ""
	var line: String = NetRules.text("coop_talking", "%s is talking to %s.") % [player_name(slot), whom if whom != "" else NetRules.text("coop_someone", "someone")]
	if own:
		_later[slot] = [key, line]
	else:
		_say(line)


## The own conversation has closed: the notices it covered, for the talks still going on.
func _say_later() -> void:
	for slot: int in _later:
		if int(locks.get(str(_later[slot][0]), -1)) == slot:
			_say(str(_later[slot][1]))
	_later.clear()


## A teammate's pick: a message line for everyone else in the level, near or far, the name in gold as in
## chat (only the last one of each speaker stays up); boxed in the copy for those who watch.
func _on_reply(slot: int, a: Array) -> void:
	if a.size() < 5 or slot == my_slot():
		return
	var o: Dictionary = _offered.get(slot, {})
	var index := int(a[4])
	if str(o.get("key", "")) != str(a[3]) or not (o["replies"] as Array).any(func(j: Variant) -> bool: return (j is int or j is float) and int(j) == index):
		return
	o["replies"] = []   # one pick a line, however often it is sent
	if Settings.coop_talks() == "off":
		return
	if Settings.coop_talks() == "subtitles":
		subtitles().reply(slot, str(o["code"]), index)
		subs.tick(0.0)
		var mine: Node = level.get("conversation")
		if subs.talks.has(slot) and subs.talks[slot]["near"] and not (mine != null and mine.visible):
			return   # in the subtitles; far off or in their own talk, a player gets the message line
	if watch != null and not watching.is_empty() and int(watching["slot"]) == slot and str(watching["key"]) == str(a[3]):
		watch.watch_reply(index)
	var conv: Node = level.get("conversation")
	var lines: Array = (conv.engine.scripts.get(str(o["code"]), {}) as Dictionary).get("lines", []) if conv != null and conv.engine != null else []
	var t: String = conv._clean(str(lines[index].get("pc", ""))).replace("\n", " ") if index >= 0 and index < lines.size() else ""
	var msgs: Node = level.get("messages")
	if t == "" or msgs == null:
		return
	for old: String in _captions.get(slot, []):
		msgs.forget(old)
	_cover()
	var who := player_name(slot) + ":"
	var rows: Array = msgs.rows_of("%s \"%s\"" % [who, t], CAPTION_ROWS)
	_captions[slot] = rows
	for n in rows.size():
		# a hair off white: a row without a name in plain white would be drawn grey, as a notice
		msgs.show_message(str(rows[n]), Color(0.999, 1, 1), who.length() if n == 0 and str(rows[n]).begins_with(who) else 0)


## The message lines keep clear of the watched copy.
func _cover() -> void:
	var msgs: Node = level.get("messages") if level != null else null
	if msgs != null:
		msgs.covered = watch.covered() if watch != null else 0.0


func _end_watch() -> void:
	watching = {}
	if watch != null:
		watch.close()


# --- talk flags (host-owned shared state) ---------------------------------------------------------------------------

func _on_flag(kind: String, talker: int, h: int, value: int) -> void:
	if applying or net == null:
		return
	send([T.COOP, my_slot(), "flag", kind, talker, h, value])


func flag_state() -> Dictionary:
	var talkers := {}
	if level != null and level.has_method("_talkers"):
		for t: Node in level._talkers():
			talkers[int(t.spawn.get("id", -1))] = t.snapshot()
	return {"flags": TalkFlags.session().snapshot().duplicate(true), "talkers": talkers}


func apply_flag_state(d: Dictionary) -> void:
	var tf: RefCounted = TalkFlags.session()
	tf.quiet = true
	if d.get("flags") is Dictionary:
		tf.restore(d["flags"])
	tf.quiet = false
	var ts: Variant = d.get("talkers")
	if ts is Dictionary and level != null and level.has_method("_talkers"):
		for t: Node in level._talkers():
			var id := int(t.spawn.get("id", -1))
			if (ts as Dictionary).has(id):
				t.restore(ts[id])


# --- conversation actions -----------------------------------------------------------------------------------------

## dialogue_actions.gd's router: true when `kw` runs on another machine instead of here.
func route(kw: String, action: String, acts: RefCounted) -> bool:
	if applying:
		return false
	_tell_turn(kw, action)
	var sp: Node = acts.speaker
	var creature := sp != null and is_instance_valid(sp) and sp.has_method("creature_type")
	var key := key_of(sp) if sp != null and is_instance_valid(sp) else ""
	if kw == "KILL":
		return false   # marks the speaker for the close (finish -> KILLNOW)
	if is_host():
		if kw in REMOVE_KW and not creature and key != "":
			send([T.COOP, my_slot(), "act", key, action])   # every machine's copy of the object goes too
		return false
	if kw in HOST_KW or (kw in REMOVE_KW and creature):
		send([T.COOP, my_slot(), "act", key, action])
		return true
	if kw in REMOVE_KW and key != "":
		send([T.COOP, my_slot(), "act", key, action])
	return false


## `slot` is, or was a moment ago, talking to `key` ("" = a speaker that is gone: to anyone).
func _note_talk(slot: int, key: String) -> void:
	if is_host():
		(_talked.get_or_add(slot, {}) as Dictionary)[key] = Time.get_ticks_msec()


func talks(slot: int, key: String) -> bool:
	if key != "" and int(locks.get(key, -1)) == slot:
		return true
	var mine: Dictionary = _talked.get(slot, {})
	for k: String in mine:
		if (key == "" or k == key) and (int(locks.get(k, -1)) == slot or Time.get_ticks_msec() - int(mine[k]) < TALK_GRACE_MS):
			return true
	return false


## A conversation action counts only from the player in that conversation, and only when some script has it (one message
## with an action of its own making could freeze the host).
func may_act(slot: int, key: String, action: String) -> bool:
	return action.length() <= 256 and talks(slot, key) and _known_action(action)


func _known_action(action: String) -> bool:
	if _script_acts.is_empty():
		_script_acts = {"KILLNOW": true, "KILL": true, "MONSTERATTACK": true}   # KILLNOW: a KILL at the close; insults: dialogue.gd
		var conv: Node = level.get("conversation")
		var engine: Variant = conv.get("engine") if conv != null else null
		var cells := []
		if engine != null:
			for c: Variant in engine.scripts:
				for row: Variant in (engine.scripts[c] as Dictionary).get("lines", []):
					cells.append(str(row.get("action", "")))
		for f: Dictionary in DialogueScript.REPLY_FIXES.values():
			cells.append(str(f.get("action", "")))
		for cell: String in cells:
			for one: String in DialogueScript.split_actions(cell):
				_script_acts[one.to_upper()] = true
	return _script_acts.has(action.strip_edges().to_upper())


## An ending from a client: one a conversation it is in can bring, or the own rule of the level being played.
func may_end(slot: int, kind: String, record: int) -> bool:
	var ls: Node = level.get("level_scripts")
	match kind:
		"endframe":
			return record >= 0 and talks(slot, "")
		"failure":
			return ls != null and int(ls.play) == 1
		"final":
			return level.get_tree().get_nodes_in_group("coded_flats").any(func(n: Node) -> bool:
				return str(n.get("talk_code")).to_upper().begins_with(ls.FINAL_CODE)) if ls != null else false
	return false


## An action from `slot`'s conversation (the host runs creature actions with the figure as the player; every
## machine removes a talking object).
func _apply_act(slot: int, key: String, action: String) -> void:
	var sp: Node = node_of(key)
	var by: Node = own_player() if slot == my_slot() else world.figures.get(slot)
	var a := DialogueActions.new()
	a.player = by
	a.speaker = sp
	var conv: Node = level.get("conversation")
	if conv != null:
		a.world_items = conv.world_items
		a.machinery = conv.machinery
		a.monsters_root = conv.monsters_root
		a.creature_codes = conv.creature_codes
		a.spawner = conv.spawner
		a.nodes = conv.nodes.call() if conv.nodes.is_valid() else null
		a.retarget = conv.retarget
	var kw := DialogueActions.keyword(action)
	if not is_host() and (kw in HOST_KW or (sp != null and sp.has_method("creature_type"))):
		return   # creatures are the host's (a mirror here)
	applying = true
	a.run(action)
	if kw == "KILL":
		a.finish()
	applying = false


# --- the table, pause, scaling --------------------------------------------------------------------------------------

func _on_table() -> void:
	if net == null:
		return
	for k: String in locks.keys():
		if not net.players.has(int(locks[k])):
			locks.erase(k)   # the talker of a player who left is free
	if not watching.is_empty() and not net.players.has(int(watching["slot"])):
		_end_watch()
	for s: int in menus.keys():
		if not net.players.has(s):
			menus.erase(s)
	if is_host():
		_rescale()
		_check_pause()


func pause_on() -> bool:
	return bool(net.settings.get("coop_pause", Settings.coop_pause()))


func _check_pause() -> void:
	if not is_host() or not started:
		return
	var all: bool = pause_on() and not net.players.is_empty()
	for s: int in net.players:
		all = all and bool(menus.get(s, false))
	if all != paused_all:
		send([T.COOP, 0, "pause", all])
		_apply_pause(all)


func _apply_pause(on: bool) -> void:
	paused_all = on
	var nf: Node = level.get("net_flow")
	if nf != null and bool(nf.get("advancing")):
		return   # the level end owns the level's process mode
	level.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_ALWAYS


## Host: every creature's health for the players present (summons are the players' own: left alone).
func _rescale() -> void:
	if not is_host() or world == null:
		return
	factor = health_factor(net.players.size())
	for m: Node in world._level_creatures():
		if m.dead or m.is_in_group("summons"):
			continue
		var st: Dictionary = m.stats
		if not m.has_meta("coop_base"):
			m.set_meta("coop_base", int(st.get("wounds_max", st.get("wounds", 1))))
		var r := rescaled(int(m.get_meta("coop_base")), int(st.get("wounds_max", 0)), int(st.get("wounds", 0)), factor)
		st["wounds_max"] = r[0]
		st["wounds"] = r[1]


func _process(delta: float) -> void:
	if not started or net == null or not net.active():
		return
	_cover()
	var mode := Settings.coop_talks()   # changed in the middle of one: the other way's is put away
	if mode != "window" and not watching.is_empty():
		_end_watch()
	if mode != "subtitles" and subs != null and not subs.talks.is_empty():
		subs.clear()
	var menu := get_tree().paused
	if menu != _menu_was:
		_menu_was = menu
		if is_host():
			menus[my_slot()] = menu
			_check_pause()
		else:
			send([T.COOP, my_slot(), "menu", menu])
	if not watching.is_empty() and not in_earshot(int(watching["slot"]), watching["pos"], EARSHOT_LEAVE):
		_end_watch()
	if is_host():
		_rescale_ms += delta * 1000.0
		if _rescale_ms >= RESCALE_MS:
			_rescale_ms = 0.0
			_rescale()


# --- endings ----------------------------------------------------------------------------------------------------------

## A session ending on this machine (level_viewer.gd show_ending): every other player sees it too.
func ending(kind: String, record: int) -> void:
	if not applying:
		send([T.COOP, my_slot(), "ending", kind, record])


# --- messages ------------------------------------------------------------------------------------------------------

func _on_game(from: int, a: Array) -> void:
	if not a.is_empty() and int(a[0]) == T.RESYNC_REQ and is_host() and from != my_slot():
		resync_to(from)
		return
	if a.size() < 3 or int(a[0]) != T.COOP or level == null or not is_instance_valid(level):
		return
	if is_host() and from != my_slot():
		a[1] = from   # a client speaks only for itself
	var slot := int(a[1])
	var kind := str(a[2])
	var relay := false
	match kind:
		"ask":
			if is_host() and a.size() >= 4:
				var key := str(a[3])
				var holder := int(locks.get(key, -1))
				if holder >= 0 and holder != slot:
					send([T.COOP, slot, "busy", key, holder], slot)
				else:
					locks[key] = slot
					_note_talk(slot, key)
					send([T.COOP, slot, "grant", key], slot)
					send([T.COOP, slot, "begin", key])
		"grant":
			if not is_host() and a.size() >= 4 and str(pending.get("key", "")) == str(a[3]):
				var n: Node = pending.get("node")
				pending = {}
				var p: Node = own_player()
				var conv: Node = level.get("conversation")
				if n != null and is_instance_valid(n) and p != null and conv != null and conv.can_start(p):
					_open(n, p, str(a[3]))
				else:
					_release(str(a[3]))
		"busy":
			if not is_host() and a.size() >= 5:
				if str(pending.get("key", "")) == str(a[3]):
					pending = {}
				locks[str(a[3])] = int(a[4])
				_say(NetRules.text("coop_busy", "%s is already talking to them.") % player_name(int(a[4])))
		"invite":
			if not is_host() and a.size() >= 4:
				var n: Node = node_of(str(a[3]))
				var p: Node = own_player()
				var conv: Node = level.get("conversation")
				if n != null and p != null and conv != null and conv.can_start(p):
					locks[str(a[3])] = my_slot()
					_open(n, p, str(a[3]))
				else:
					_release(str(a[3]))
		"cut":   # the host's: the creature this player talks to was attacked
			if not is_host() and a.size() >= 4 and slot == my_slot():
				_cut(str(a[3]))
		"begin":   # the host's own word only: it hands out the talkers
			if not is_host() and a.size() >= 4:
				locks[str(a[3])] = slot
		"end":
			if a.size() >= 4:
				_later.erase(slot)
				_offered.erase(slot)
				if subs != null and subs.talks.has(slot) and str(subs.talks[slot]["key"]) == str(a[3]):
					subs.end(slot)
				if str(_noticed.get(slot, {}).get("key", "")) == str(a[3]):
					_noticed[slot]["key"] = ""   # the next talk, with the same one too, is a new one
				if int(locks.get(str(a[3]), -1)) == slot:
					locks.erase(str(a[3]))
					_note_talk(slot, str(a[3]))
				if not watching.is_empty() and int(watching["slot"]) == slot:
					watching = {}
					if watch != null:
						watch.watch_end()
			relay = true
		"line":
			_on_line(slot, a)
			relay = true
		"reply":
			_on_reply(slot, a)
			relay = true
		"outcome":
			if is_host() and from != my_slot() and not (a.size() >= 6 and talks(slot, str(a[3]))):
				return
			_on_outcome(slot, a)
			relay = true
		"flag":
			if a.size() >= 7:
				TalkFlags.session().apply_change(str(a[3]), int(a[4]), int(a[5]), int(a[6]))
			relay = true
		"flags":
			if not is_host() and a.size() >= 4 and a[3] is Dictionary:
				apply_flag_state(a[3])
		"act":
			if a.size() >= 5 and (not is_host() or from == my_slot() or may_act(slot, str(a[3]), str(a[4]))):
				_apply_act(slot, str(a[3]), str(a[4]))
				var sp: Node = node_of(str(a[3]))
				relay = sp != null and not sp.has_method("creature_type")   # an object: every machine's copy
		"menu":
			if is_host() and a.size() >= 4:
				menus[slot] = bool(a[3])
				_check_pause()
		"pause":
			if not is_host() and a.size() >= 4:
				_apply_pause(bool(a[3]))
		"ending":
			if is_host() and from != my_slot() and not (a.size() >= 5 and may_end(slot, str(a[3]), int(a[4]))):
				return
			if a.size() >= 5 and level.has_method("show_ending"):
				applying = true
				level.show_ending(str(a[3]), int(a[4]))
				applying = false
			relay = true
		_:
			CoopSave.on_message(self, slot, kind, a)
	if relay and is_host() and from != my_slot():
		net.relay_game(from, a)


## A reconnect's resync: the talk flags and the talking objects too (net_shared.gd sends the rest).
func resync_to(slot: int) -> void:
	if is_host():
		send([T.COOP, 0, "flags", flag_state()], slot)


# --- saves (coop_save.gd) ---------------------------------------------------------------------------------------

## Host: the party's records for a save.
func gather_party() -> Dictionary:
	return await CoopSave.gather(self)


## Host: load `data` for everyone. "" or why not.
func host_load(data: Dictionary) -> String:
	var row := CoopSave.map_row_for(str(data.get("level", "")))
	var why := CoopSave.host_load(self, data, row)
	if why != "":
		_say(NOT_COOP_MAP)
	else:
		go_to_load(str(row.get("file", "")), int(row.get("play", 1)), str(row.get("id", "")), str(row.get("hash", "")), data)
	return why


## Every machine: on to the save's map, as to the next level (net_session.gd next_level, then app.gd).
func go_to_load(file: String, play: int, map_id: String, map_hash: String, data: Dictionary) -> void:
	var app: Node = level.get("app")
	if app == null or not app.has_method("net_load_level"):
		return
	net.next_level()
	if not is_host():
		net.rejoined = true
	app.net_load_level.call_deferred(file, play, map_id, map_hash, data)
