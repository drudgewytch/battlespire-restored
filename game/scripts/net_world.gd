extends Node
## Made by the level when a network map opens its pre-game room (level_viewer.gd `_open_net_room`), started with the
## game.
##
## Authority (kept as the original splits it; the host is the star's centre and relays):
## - each player owns its own movement (LocalData 4, 20 Hz absolute snapshots), its death (UserDeath 23) and the hits
##   it deals: a blow on a creature goes to the host (U2MAttack 17), a blow on a player to that player (U2UAttack 15;
##   friendly fire on); a lunge into a player is pushed by the victim (UserKnock 21, 0x674D9)
## - the host owns the creatures: AI, movement (MonsterMove 20, batched), hurts and deaths (MonsterDeath 24), their
##   blows on players (M2UAttack 16), their spells (MonsterSpell 13), the knockback of a lunge into one (MonsterKnock
##   22), summons (Summon 63), and the ids of creatures and run-time items (the creature table 110 at the start
##   replaces each client's own population; a stuck arrow's item id, ArrowStuck 48)
## - spells: a missile runs on every machine (UserSpell 12 / MonsterSpell 13) and only the copy on the target's
##   authority applies it; a touch spell goes to the target's authority (InternalSpell 14). Offline play has no
##   NetWorld at all. builds on the hooks: creature_killed, player_died.

signal creature_killed(id: int, killer_slot: int)
signal player_died(slot: int, killer_slot: int)

const NetCodec := preload("res://scripts/net_codec.gd")
const NetInterp := preload("res://scripts/net_interp.gd")
const RemotePlayer := preload("res://scripts/remote_player.gd")
const Combat := preload("res://scripts/combat.gd")
const Spells := preload("res://scripts/spells.gd")
const Character := preload("res://scripts/character.gd")
const Items := preload("res://scripts/items.gd")
const MagicItems := preload("res://scripts/magic_items.gd")
const NetShared := preload("res://scripts/net_shared.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const Projectile := preload("res://scripts/spell_projectile.gd")
const ArrowProjectile := preload("res://scripts/arrow_projectile.gd")
const SpellCaster := preload("res://scripts/spell_caster.gd")
const BloodEffect := preload("res://scripts/blood_effect.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const Water := preload("res://scripts/water.gd")
const NetFlow := preload("res://scripts/net_flow.gd")
const HostChecks := preload("res://scripts/host_checks.gd")
const T := NetCodec.T

const TICK_MS := 50.0          # own snapshot and the host's creature batch, 20 a second
const NEAR_UNITS := 2048.0     # a moving creature this close to any player goes in every batch (20 Hz), others in every other (10 Hz)
const IDLE_PER_BATCH := 4      # creatures refreshed round-robin per batch (the original: one per 3-tick cycle)
const STATS_MS := 1000.0       # the own record is compared this often (the original: one change per LocalData cycle)
const KNOCK_PUSH_F := 200      # code (0x61BD6): UserKnock's 0x439B8(own char, 200, angle, 20)
const KNOCK_PUSH_V := 20
const NO_SLOT := 255
const TABLE_ROWS := 8          # creature table rows per message
const TABLE_MAX_ROWS := 4096    # a creature table never holds more rows (reassembly cap)
## Types a client sends whose origin slot (index 1) the host overwrites with the sender's before using or relaying.
const ORIGIN_AT_1 := [T.USER_SPELL, T.INTERNAL_SPELL, T.U2U_ATTACK, T.U2M_ATTACK, T.USER_KNOCK, T.MONSTER_KNOCK,
	T.USER_DEATH, T.STATS, T.FIRE_ARROW, T.ARROW_HIT, T.DISPEL_SIGIL, T.CHARACTER, T.PLAYER_HURT]

var level: Node = null
var net: Node = null
var started := false
var figures := {}               # slot -> RemotePlayer
var creatures := {}             # net id -> Monster
var next_id := 1
var clock_ms := 0.0             # own sender clock (LocalData / MonsterMove time)
var tick_ms := TICK_MS
var table_applied := false      # client: the host's creature table has replaced the level's own
var _acc := 0.0
var _seq := 0
var _batch := 0
var _rr := 0
var _last_sent := {}            # host: id -> [pos, yaw code, anim, flags]
var _moving := {}               # host: id -> its last batch row was a change
var _creature_interp := {}      # client: id -> NetInterp
var _player_interp := {}        # slot -> NetInterp
var _stats_ms := 0.0
var _stats_last: Dictionary = {}
var _was_dead := false
var _hit_queue: Array = []      # figures with blows to send
var _table_parts: Array = []    # client: the creature table so far
var _pending_stats := {}        # slot -> an own record that came before its figure
var dispelled := 0              # sigils dispelled by other players' DispelSigil (tests)
var story_of := {}              # slot -> the story items its record says it carries: [index in NetRules.STORY_ITEMS, uid]
var keys_of := {}               # slot -> the critical items that player's record says it carries (the host drops them when it leaves)
var last_pos := {}              # slot -> where that player's figure was last drawn
var checks: RefCounted = null   # HOST CHECKS (host_checks.gd), when on


func setup(lv: Node, session: Node) -> void:
	level = lv
	net = session
	name = "net_world"
	add_to_group("net_world")
	# a menu that pauses this machine (makes them stop pausing in network play, clip section 8) doesn't stop the
	# snapshots: the others keep seeing this player and, on the host, the creatures' last places
	process_mode = Node.PROCESS_MODE_ALWAYS
	net.game.connect(_on_game)
	net.game_fast.connect(_on_fast)
	net.changed.connect(_sync_figures)
	lv.set("net_world", self)


func is_host() -> bool:
	return net != null and net.is_host()


func my_slot() -> int:
	return int(net.my_slot) if net != null else 0


## StartGame has placed this player: the figures, the creature table (host), the own record; the network rules for the
## own player (+0x176 := play number, 0x36351; Dispel Sigil in the book, 0x29833).
func begin() -> void:
	started = true
	SpellCaster.network_game = true
	Spells.set_game_rules(net.settings if net != null and net.get("settings") is Dictionary else {})
	var p: Node = level.get("player")
	if p != null and p.get("caster") != null:
		p.caster.caster_level = int(level.play_number())
		p.caster.level_number = int(level.play_number())
		# 0x29833 puts Dispel Sigil at entry 0 of every network player's book. only on a map with sigils (deathmatch
		# maps have none), and at the end of the list
		var sg: Variant = level.get("sigils")
		var has_sigils: bool = sg != null and not (sg.get("sigils") as Dictionary).is_empty()
		if has_sigils and not p.caster.book.has(Spells.DISPEL_SIGIL):
			var t := Spells.template(Spells.DISPEL_SIGIL)
			if not t.is_empty():
				p.caster.book[Spells.DISPEL_SIGIL] = t.duplicate(true)
	_sync_figures()
	if not is_host() and not table_applied:
		for m: Node in _level_creatures():
			m.net_mirror = true   # the level's own creatures wait for the host's table without thinking
	if is_host():
		assign_ids()
		send_creature_table(-1)
		_ensure_checks()
		if checks != null:
			for sl: int in net.players:
				checks.spawned(sl)   # every start is a (re)spawn
	if is_host():
		_send_class()
	else:
		send_character()   # first, so the host takes what follows (net_session.gd game_gate)
	_send_stats(true)


## The scoreboard's class column: the own class name in the lobby record.
func _send_class() -> void:
	var own: Node = level.get("player") if level != null else null
	if own != null and net != null:
		net.set_profile({"class": str(own.stats.get("class_name", ""))})


## The own character's summary to the host (its checks: the budget, the gear); also after a class change on the ready
## screen.
func send_character() -> void:
	if net != null and net.active():
		_send_class()
	if is_host() or net == null or not net.active():
		return
	var own: Node = level.get("player") if level != null else null
	if own != null:
		var book: Dictionary = own.caster.book if own.get("caster") != null else {}
		net.send_game([T.CHARACTER, my_slot(), HostChecks.character_summary(own.stats, own.inventory, book)])


## Host: the creature table (110) in parts (a message stays well under the session's 64 KB cap); also to one
## reconnecting slot.
func send_creature_table(to_slot: int) -> void:
	var rows := creature_table()
	var parts := maxi(ceili(rows.size() / float(TABLE_ROWS)), 1)
	for k in parts:
		net.send_game([T.CREATURE_TABLE, rows.slice(k * TABLE_ROWS, (k + 1) * TABLE_ROWS), k, parts], to_slot)


func _exit_tree() -> void:
	SpellCaster.network_game = false   # back to single player rules
	Spells.set_game_rules({})
	if net != null and is_instance_valid(net) and net.get("game_gate") is Callable and net.game_gate.is_valid() \
			and net.game_gate.get_object() == self:
		net.game_gate = Callable()


func _ensure_checks() -> void:
	if checks != null or not is_host() or not HostChecks.wanted(net):
		return
	checks = HostChecks.new(self)
	net.game_gate = _gate   # nothing from a client before its checked CHARACTER
	net.reconnected.connect(func(slot: int) -> void:
		if checks != null:
			checks.spawned(slot))
	net.changed.connect(func() -> void:
		if checks != null:
			for sl: int in checks.fails.keys() + checks.hist.keys():
				if not net.players.has(sl):
					checks.forget(sl))


## A client's game message is let in only once its CHARACTER was checked; the CHARACTER itself and the resync request
## (a drop-in's, sent before it) always are.
func _gate(from: int, t: int) -> bool:
	if t == T.CHARACTER or t == T.RESYNC_REQ:
		return true
	return net.checked_chars.has(from)


# --- figures --------------------------------------------------------------------------------------------------------

func figure_list() -> Array:
	return figures.values().filter(func(f: Node) -> bool: return is_instance_valid(f) and not f.is_queued_for_deletion())


## 8-bots: what creatures may target besides the level's own players: every figure but a bot's, and the bots' bodies
## (the host's; a client has no bodies).
func target_list() -> Array:
	var out := figure_list().filter(func(f: Node) -> bool: return not f.is_in_group("net_remote") or f.is_in_group("actors"))
	var bm: Node = level.get("bot_manager") if level != null else null
	if bm != null:
		out.append_array(bm.bodies())
	return out


## The session's table changed: a figure for every other player in it, none for those who left (a drop mid-game).
func _sync_figures() -> void:
	if not started or level == null or net == null:
		return
	var changed := false
	for s: int in net.players:
		if s != my_slot() and figures.has(s) and is_instance_valid(figures[s]):
			var fr: Dictionary = net.players[s]   # a class change on the ready screen may bring a saved character's name and sex
			if str(figures[s].player_name) != str(fr.get("name", "")) or str(figures[s].sex) != ("F" if str(fr.get("sex", "M")) == "F" else "M"):
				figures[s].setup(s, fr)
		if s == my_slot() or figures.has(s):
			continue
		var f: Node = RemotePlayer.new()
		f.setup(s, net.players[s])
		f.net_world = self
		if level.get("net_coop") != null:
			f.team = 0   # one team in modern co-op (the colour stays on the figure)
			f.stats["team"] = 0
		f.visible = false   # until its first snapshot
		level.add_child(f)
		if bool(net.players[s].get("bot", false)) and is_host():
			f.remove_from_group("actors")   # 8-bots: the host's bot figure is drawn; its body is the target
			f.body_sounds = true   # its body plays its own combat sounds
			f.host_bot = true
			f.collision_layer = 0   # its body is the solid one (remote_player.gd host_bot)
		figures[s] = f
		_player_interp[s] = NetInterp.new()
		if _pending_stats.has(s):
			_apply_stats(s, _pending_stats[s])
			_pending_stats.erase(s)
		changed = true
	for s: int in figures.keys():
		if not net.players.has(s):
			var f: Node = figures[s]
			_left(s)
			figures.erase(s)
			_player_interp.erase(s)
			_respawn_wait.erase(s)
			if is_instance_valid(f):
				f.queue_free()
			changed = true
	if changed and level.has_method("_queue_retarget"):
		level._queue_retarget()


## A player left or was booted (0x63E1B / 0x63BEB): on the host, while the level runs ([0x16FFBB]), its keys and goal
## items go down where its figure last stood (0x63C46 / 0x63E5E -> 0x60297); the host's holders reach everyone.
func _left(s: int) -> void:
	var keys: Array = keys_of.get(s, []) + (_story_items(s) if is_host() else [])
	keys_of.erase(s)
	story_of.erase(s)
	var at: Variant = last_pos.get(s)
	last_pos.erase(s)
	var ns: Node = level.get("net_shared")
	if not is_host() or keys.is_empty() or ns == null:
		return
	if at == null and level.has_method("start_spot_for"):
		at = level.start_spot_for(net.places.get(s))   # never drawn here: its start spot
	if at is Vector3:
		for pair: Array in ns.drop_for_leaver(keys, at):
			var i := story_index(pair[0])
			if i >= 0 and int(pair[1]) >= 0:
				net.story_put[int(pair[0]["uid"])] = i   # lying there now: not the leaver's any more


## The figure's smoothing still held the snapshots from before the death, so it was drawn at the old spot (and slid)
## before the new one. On RESPAWN the stream is forgotten and the figure hidden until a snapshot from within
## RESPAWN_NEAR_M of the new spot arrives (an older one still on its way is dropped), or RESPAWN_WAIT_MS has gone.
const RESPAWN_NEAR_M := 3.0
const RESPAWN_WAIT_MS := 1000.0
var _respawn_wait := {}   # slot -> [the respawn spot, clock_ms]


func figure_respawned(s: int, pos: Vector3) -> void:
	var f: Node = figures.get(s)
	if f == null or not is_instance_valid(f):
		return
	var it: NetInterp = _player_interp.get(s)
	if it != null:
		it.reset()
	f.visible = false
	(f as Node3D).global_position = pos
	_respawn_wait[s] = [pos, clock_ms]


func _apply_local(d: Dictionary) -> void:
	var s := int(d["slot"])
	if s == my_slot():
		return
	var f: Node = figures.get(s)
	if f == null:
		return
	if _respawn_wait.has(s):
		var w: Array = _respawn_wait[s]
		if (d["pos"] as Vector3).distance_to(w[0]) > RESPAWN_NEAR_M and clock_ms - float(w[1]) < RESPAWN_WAIT_MS:
			return   # sent before the respawn
		_respawn_wait.erase(s)
	(_player_interp[s] as NetInterp).push(float(d["time"]), d["pos"], float(d["yaw"]))
	f.apply_state(int(d["state"]))


# --- the frame ------------------------------------------------------------------------------------------------------

## The host's body of the bot playing `slot`, or null (a client, or a person's slot).
func _host_bot_body(slot: int) -> Node:
	if not is_host():
		return null
	var bm: Node = level.get("bot_manager") if level != null else null
	if bm == null or not bm.bots.has(slot):
		return null
	var b: Variant = bm.body_of(slot)
	return b if is_instance_valid(b) and b is Node3D else null


func _process(delta: float) -> void:
	if not started or net == null or not net.active():
		return
	var ms := delta * 1000.0
	clock_ms += ms
	if checks != null:
		checks.tick(ms)
	for s: int in figures:
		var f: Node = figures[s]
		var it: NetInterp = _player_interp.get(s)
		if it == null or not is_instance_valid(f):
			continue
		var smp := it.sample(ms)
		if smp.is_empty():
			continue
		# A figure is drawn only in the viewer's own interior or level (SubmapChange 55)
		var iz: Node = level.get("interiors")
		f.visible = iz == null or str(f.zone) == str(iz.zone)
		var at: Vector3 = smp["pos"]
		var yw := float(smp["yaw"])
		var bb: Node = _host_bot_body(s)
		if bb != null and not f.has_meta("own_body"):
			# The bot's body ignores its own figure (creature layer, drawn on the body): it overlapped it all the
			# time, and every move pushed against it
			f.set_meta("own_body", true)
			if bb.has_method("pass_through"):
				bb.pass_through(f)   # dropped when the figure is deleted (no stale exception)
			else:
				(bb as PhysicsBody3D).add_collision_exception_with(f)
		if bb != null:
			# The host's bot figure is drawn where its body is (the missiles' and blows' target), not 100 ms behind it
			# on the network's interpolation (NetInterp.DELAY), which put a strafing bot's drawing a third of a metre
			# or more off its body ("170 fps but jittery"): where the body is drawn this frame (physics
			# interpolation), not its last physics step: at 60 steps a second the bots hopped on a faster screen
			var drawn := (bb as Node3D).get_global_transform_interpolated()
			at = bb.bot_drawn_position(Engine.get_physics_interpolation_fraction()) if bb.has_method("bot_drawn_position") else drawn.origin
			yw = drawn.basis.get_euler().y
		f.deep_water = Water.level != Water.NONE and at.y < Water.surface_y(Water.level) - RemotePlayer.WATER_DEEP
		f.set_from(at, yw, smp["moving"])
		last_pos[s] = at
	if not is_host():
		for id: int in _creature_interp:
			var m: Node = creatures.get(id)
			if m == null or not is_instance_valid(m) or m.dead:
				continue
			var smp: Dictionary = (_creature_interp[id] as NetInterp).sample(ms)
			if not smp.is_empty():
				m.global_position = smp["pos"]
				m.yaw = smp["yaw"]
				m.rotation = Vector3(0, smp["yaw"], 0)
	_flush_hits()
	_watch_own_death()
	_acc += ms
	if _acc >= tick_ms:
		_acc = fmod(_acc, tick_ms) if _acc < 4.0 * tick_ms else 0.0
		_tick()
	_stats_ms += ms
	if _stats_ms >= STATS_MS:
		_stats_ms = 0.0
		_send_stats(false)


func _tick() -> void:
	var p: Node3D = level.get("player")
	if p != null and is_instance_valid(p) and not p.has_meta("absent"):   # a dedicated host's player sends nothing
		_seq += 1
		net.send_fast(NetCodec.pack_local(my_slot(), _seq, int(clock_ms), p.global_position, p.global_rotation.y,
			NetCodec.state_word(p)))
	if is_host():
		send_creatures()


# --- the own record (Skills / Attributes / Armor / Wounds, 39-42) ---------------------------------------------------

## A spell is paid for when it is readied (spell_caster.gd ready_spell), so the record's "sp" already lacks it while it
## waits to be cast; "held" says what the readied spell cost, for the host's count (host_checks.gd record).
static func _held_cost(p: Node) -> int:
	var c: Variant = p.get("caster")
	if c == null or not (c.get("readied") is Dictionary) or (c.readied as Dictionary).is_empty():
		return 0
	return maxi(int((c.readied as Dictionary).get("cost", 0)), 0)


## What a blow at this player is rolled against on the other machines.
func own_record(body: Node = null) -> Dictionary:
	var p: Node = body if body != null else level.get("player")
	if p == null:
		return {}
	var st: Dictionary = p.stats
	var arm := []
	for loc in 6:
		arm.append(int(p.armour_at(loc)) if p.has_method("armour_at") else 0)
	return {"player": true, "sex": str(st.get("sex", "M")), "attributes": (st.get("attributes", {}) as Dictionary).duplicate(),
		"skills": (st.get("skills", {}) as Dictionary).duplicate(), "wounds": int(st.get("wounds", 0)),
		"wounds_max": int(st.get("wounds_max", 0)), "flags": int(st.get("flags", 0)), "weapon_type": int(st.get("weapon_type", -1)),
		"shield": int(st.get("shield", 0)), "armour": arm, "sp": int(st.get("spell_points", 0)), "held": _held_cost(p),
		"rapid": bool(st.get("rapid_healing", false)),   # a healer's Cure Health on a friend heals twice as much too
		"keys": NetFlow._criticals(p.inventory.items).map(func(it: Dictionary) -> Dictionary: return it.duplicate(true)) if p.get("inventory") != null else [],
		"story": _story_carried(p)}


## The own story items (NetRules.STORY_ITEMS) as [index of that list, uid]; modern co-op only.
func _story_carried(p: Node) -> Array:
	if p.get("inventory") == null or not level.has_method("coop_story") or not level.coop_story():
		return []
	var out := []
	for it: Dictionary in NetShared._all_carried(p.inventory.items):
		var i := story_index(it)
		if i >= 0:
			out.append([i, int(it.get("uid", -1))])
	return out


static func story_index(it: Dictionary) -> int:
	for i in NetRules.STORY_ITEMS.size():
		var n: Array = NetRules.STORY_ITEMS[i]
		if int(it.get("type", -1)) == n[0] and (n[1] < 0 or int(it.get("id", -1)) == n[1]):
			return i
	return -1


## Host: the story items of a player who left, to put down. Nothing is ever doubled: only an item nobody else carries and
## that lies nowhere in the level; a new one with the old one's uid, which a reconnecting player's pack then loses
## (net_shared.gd apply_resync), whoever has it by now (net.story_put).
func _story_items(slot: int) -> Array:
	var out := []
	if not level.has_method("coop_story") or not level.coop_story():
		return out
	var there := {}
	for h: Dictionary in level.world_items.holders.values():
		for it: Dictionary in NetShared._all_carried(h["items"]):
			there[story_index(it)] = true
	var own: Node = level.get("player")
	if own != null:
		for e: Array in _story_carried(own):
			there[e[0]] = true
	for s: int in story_of:
		if s != slot:
			for e: Array in story_of[s]:
				there[e[0]] = true
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for e: Array in story_of.get(slot, []):
		net.story_put.erase(e[1])
		if there.has(e[0]):
			continue
		there[e[0]] = true
		var n: Array = NetRules.STORY_ITEMS[e[0]]
		var it: Dictionary = Items.make(n[0], 0, 0) if n[1] < 0 else MagicItems.make_on(n[0], n[1], int(level.play_number()), rng)
		it["uid"] = e[1]
		out.append(it)
	return out


func _send_stats(force: bool) -> void:
	if net != null and net.get("dedicated") == true:
		return   # no player, no record
	var r := own_record()
	if r.is_empty() or (not force and r == _stats_last):
		return
	_stats_last = r
	net.send_game([T.STATS, my_slot(), r])


func _apply_stats(s: int, r: Variant) -> void:
	if not (r is Dictionary):
		return
	if checks != null:
		checks.record(s, r)
	if (r as Dictionary).get("keys") is Array:   # only critical items, as dictionaries
		keys_of[s] = (r["keys"] as Array).filter(func(it: Variant) -> bool:
			return it is Dictionary and int((it as Dictionary).get("type", -1)) in NetRules.CRITICAL_TYPES)
	if (r as Dictionary).get("story") is Array:
		story_of[s] = (r["story"] as Array).slice(0, 64).filter(func(e: Variant) -> bool:
			return e is Array and e.size() == 2 and e[0] is int and e[1] is int and e[0] >= 0 and e[0] < NetRules.STORY_ITEMS.size() and e[1] > 0)
	var f: Node = figures.get(s)
	if f == null:
		_pending_stats[s] = r   # it came before this machine made the figure (its own start timer): kept for it
		return
	var rec: Dictionary = r
	var st: Dictionary = f.stats
	for k: String in ["attributes", "skills"]:
		if rec.get(k) is Dictionary:
			st[k] = rec[k]
	for k: String in ["wounds", "wounds_max", "weapon_type", "shield"]:
		if rec.get(k) is int:
			st[k] = rec[k]
	if rec.get("armour") is Array and (rec["armour"] as Array).size() == 6:
		st["armour"] = rec["armour"]
	f.shield_known = int(st.get("shield", 0))
	if rec.get("flags") is int:   # the effect flags; Invisibility follows the state word (apply_state)
		st["flags"] = (int(rec["flags"]) & ~Spells.F_INVISIBILITY) | (int(st.get("flags", 0)) & Spells.F_INVISIBILITY)
	st["rapid_healing"] = rec.get("rapid") is bool and bool(rec["rapid"])
	st["player"] = true


# --- creatures: the host ---------------------------------------------------------------------------------------------

func _level_creatures() -> Array:
	var out := []
	var root: Node = level.get("monsters_root")
	if root == null:
		return out
	for m: Node in root.get_children():
		if "ai" in m and not m.is_queued_for_deletion():
			out.append(m)
	return out


## Host: every creature of the level gets the next id, in scene order (the original's 0x64FAE indices).
func assign_ids() -> void:
	for m: Node in _level_creatures():
		if int(m.net_id) == 0:
			_register(m)


func _register(m: Node) -> void:
	m.net_id = next_id
	next_id += 1
	m.net_world = self
	creatures[int(m.net_id)] = m


func _row(m: Node) -> Dictionary:
	var r: Dictionary = m.snapshot()
	r["net_id"] = int(m.net_id)
	r["carried"] = []   # loot travels with the shared items
	return r


## The level-start creature table (110): every creature's saved-game snapshot plus its id.
func creature_table() -> Array:
	var rows := []
	for m: Node in _level_creatures():
		if int(m.net_id) > 0:
			rows.append(_row(m))
	return rows


## A creature made during play on the host (a summon, a script's SUMMON): an id, and the clients make its mirror.
func creature_added(m: Node) -> void:
	if not is_host() or not started or not is_instance_valid(m) or int(m.net_id) > 0:
		return
	_register(m)
	net.send_game([T.CREATURE_SPAWN, "add", _row(m)])


func creature_removed(m: Node) -> void:
	if not is_host() or int(m.net_id) == 0:
		return
	creatures.erase(int(m.net_id))
	_last_sent.erase(int(m.net_id))
	_moving.erase(int(m.net_id))
	net.send_game([T.CREATURE_SPAWN, "remove", int(m.net_id)])


## The row's animation byte: the ANIMS index (low 3 bits) and how many times the host's sprite (re)started a set (high
## 5 bits). Creatures froze on the other machines in a fight: a creature
## swinging again sends "attack" again, an unchanged row, so the mirror played its first swing and held the last frame.
func _anim_code(m: Node) -> int:
	var i := maxi(NetCodec.ANIMS.find(str(m.sprite.anim)), 0)
	return i | ((int(m.sprite.starts) & 0x1F) << 3)


func _flags_of(m: Node) -> int:
	var f := 0
	if not m.visible or float(m.get("_hidden_ms")) > 0.0:
		f |= NetCodec.CF_HIDDEN
	if int(m.stats.get("flags", 0)) & Spells.F_INVISIBILITY:
		f |= NetCodec.CF_INVISIBLE
	if int(m.stats.get("cloak", 0)) != 0:
		f |= NetCodec.CF_CLOAK   # the host works the creature's cloak out
	if m.ai != null and m.ai.refuses_talk():
		f |= NetCodec.CF_NO_TALK   # angry, fleeing or hunting a player: a client's Select is refused too
		if not m.ai.refusal_rollable():
			f |= NetCodec.CF_FLEEING   # fleeing, so a client's Personality roll is not made
	return f


func _near_player(pos: Vector3) -> bool:
	var p: Node3D = level.get("player")
	if p != null and MonsterMath.dist3d(pos, p.global_position) <= NEAR_UNITS:
		return true
	for f: Node in figure_list():
		if MonsterMath.dist3d(pos, f.global_position) <= NEAR_UNITS:
			return true
	return false


## Host: one MonsterMove batch (0x666B8, every cycle): creatures whose place, heading, animation or flags changed (the
## near ones every batch, the far ones every other batch), then IDLE_PER_BATCH others round-robin.
func send_creatures() -> void:
	_batch += 1
	var rows := []
	var taken := {}
	var live := []
	for id: int in creatures:
		var m: Node = creatures[id]
		if not is_instance_valid(m) or m.dead or m.frozen:
			continue
		live.append(id)
		var row := {"id": id, "pos": m.global_position, "yaw": float(m.yaw), "anim": _anim_code(m), "flags": _flags_of(m)}
		var last: Variant = _last_sent.get(id)
		var changed: bool = last == null or (last[0] as Vector3).distance_to(row["pos"]) > 0.005 \
			or int(last[1]) != NetCodec.yaw_code(row["yaw"]) or int(last[2]) != row["anim"] or int(last[3]) != row["flags"]
		# a creature that just stopped goes out once more, unchanged: the receivers stop it there instead of carrying
		# it on (the original's MonsterIdle when the moving flag clears, 0x666B8)
		var stopping: bool = not changed and bool(_moving.get(id, false))
		if (changed or stopping) and (_batch % 2 == 0 or _near_player(row["pos"])):
			rows.append(row)
			taken[id] = true
			_moving[id] = changed
	if not live.is_empty():
		for k in mini(IDLE_PER_BATCH, live.size()):
			_rr = (_rr + 1) % live.size()
			var id: int = live[_rr]
			if taken.has(id):
				continue
			var m: Node = creatures[id]
			rows.append({"id": id, "pos": m.global_position, "yaw": float(m.yaw), "anim": _anim_code(m), "flags": _flags_of(m)})
			taken[id] = true
	for r: Dictionary in rows:
		_last_sent[int(r["id"])] = [r["pos"], NetCodec.yaw_code(r["yaw"]), r["anim"], r["flags"]]
	var i := 0
	while i < rows.size():
		net.send_fast(NetCodec.pack_creatures(int(clock_ms), rows.slice(i, i + NetCodec.MAX_ROWS)))
		i += NetCodec.MAX_ROWS


## Host: a creature hurt (not killed): every client shows the blood, the hurt cry and the wounds.
func creature_hurt(m: Node, bled: bool) -> void:
	if is_host() and started and int(m.net_id) > 0:
		net.send_game([T.CREATURE_HURT, int(m.net_id), int(m.stats.get("wounds", 0)), bled])


## Host: a creature died (the authoritative MonsterDeath, 0x645E5): the killer is the last blow's dealer (+0x2DF).
func creature_died(m: Node) -> void:
	if not is_host() or int(m.net_id) == 0:
		return
	var killer := _slot_of(m.last_by)
	if started:
		net.send_game([T.MONSTER_DEATH, int(m.net_id), killer])
		_kill_line(m, killer)   # 0x436AE: the host's own line
	creature_killed.emit(int(m.net_id), killer)


## 0x5F68F: a creature's death with a killer (no killer, slot 0xFF: nothing) says the kill line on this machine, by
## whether the killer is this machine's player or another one within hearing (0x5F4CA: the killer's player within
## 0x2000 units of this one).
func _kill_line(m: Node, killer: int) -> void:
	var p: Node = level.get("player") if level != null else null
	if killer == NO_SLOT or killer < 0 or p == null or not (p is Node3D):
		return
	var local := killer == my_slot()
	var near := false
	if not local:
		var f: Variant = figures.get(killer)
		near = f is Node3D and is_instance_valid(f) \
			and MonsterMath.dist3d((f as Node3D).global_position, (p as Node3D).global_position) < NetRules.HEAR_UNITS
	var line := NetRules.creature_kill_line(str(m.creature.get("name", "")), local, near, randi())
	if line != "":
		p.message.emit(line)


## The slot `n` plays for (the own player, a bot body, a figure), else NO_SLOT. Public for net_flow / bot_manager.
func slot_of(n: Variant) -> int:
	return _slot_of(n)


func _slot_of(n: Variant) -> int:
	if n == null or not is_instance_valid(n):
		return NO_SLOT
	if n == level.get("player"):
		return my_slot()
	if n.get("bot") == true:
		return int(n.bot_slot)   # 8-bots: a bot body on the host
	if n.get("slot") != null and (n as Node).is_in_group("net_remote"):
		return int(n.slot)
	return NO_SLOT


# --- creatures: a client ---------------------------------------------------------------------------------------------

## The host's table (110): the level's own creatures go; a mirror for each row (the saved-game restore).
func apply_table(rows: Variant) -> void:
	if is_host() or not (rows is Array):
		return
	var list := []
	for r: Variant in rows:
		if r is Dictionary and int(r.get("net_id", 0)) > 0:
			list.append(r)
	level.restore_monsters(list)
	creatures.clear()
	_creature_interp.clear()
	for m: Node in _level_creatures():
		_mirror(m)
	table_applied = true


func _mirror(m: Node) -> void:
	if int(m.net_id) <= 0:
		m.queue_free()
		return
	m.net_mirror = true
	m.net_world = self
	m.carried = []
	creatures[int(m.net_id)] = m


func _apply_creatures(d: Dictionary) -> void:
	for r: Dictionary in d["rows"]:
		var id := int(r["id"])
		var m: Node = creatures.get(id)
		if m == null or not is_instance_valid(m) or m.dead:
			continue   # an id this client doesn't have (yet): ignored
		var it: NetInterp = _creature_interp.get(id)
		if it == null:
			it = NetInterp.new()
			_creature_interp[id] = it
		it.push(float(d["time"]), r["pos"], float(r["yaw"]))
		var code := int(r["anim"])
		var anim: String = NetCodec.ANIMS[clampi(code & 7, 0, NetCodec.ANIMS.size() - 1)]
		var again: bool = code >> 3 != int(m.get_meta("anim_starts", code >> 3)) and anim in ["attack", "stun"]
		m.set_meta("anim_starts", code >> 3)
		if anim != "death" and (str(m.sprite.anim) != anim or again):
			if again:
				m.sprite.finished = true   # the same set from its start: the host started it again
			m.sprite.play(anim, anim != "attack" and anim != "stun", anim == "special")
		var hidden := int(r["flags"]) & NetCodec.CF_HIDDEN != 0
		if hidden == m.visible:
			m._set_present(not hidden)
		var fl := int(m.stats.get("flags", 0))
		m.stats["flags"] = fl | Spells.F_INVISIBILITY if int(r["flags"]) & NetCodec.CF_INVISIBLE else fl & ~Spells.F_INVISIBILITY
		if int(r["flags"]) & NetCodec.CF_CLOAK:
			m.stats["cloak"] = 0xC0
		else:
			m.stats.erase("cloak")
		m.set_meta("no_talk", int(r["flags"]) & NetCodec.CF_NO_TALK != 0)
		m.set_meta("no_talk_fled", int(r["flags"]) & NetCodec.CF_FLEEING != 0)


## A blow at a mirror on this client: the own player's goes to the host (U2MAttack 17; the original's 0x663D9 with the
## knock flag); anyone else's isn't this machine's to send.
func mirror_hit(m: Node, n: int, by: Node, critical: bool) -> void:
	if by == null or by != level.get("player") or n <= 0:
		return
	net.send_game([T.U2M_ATTACK, my_slot(), int(m.net_id), n, critical])


## The own player swung at a mirror (hit or miss): the host's creature turns on its figure (0x42746 runs on the
## swinger's machine in the original, which sends nothing for a miss; the port tells the host).
func mirror_attacked(m: Node, by: Node) -> void:
	if by != null and by == level.get("player") and int(m.net_id) > 0:
		net.send_game([T.MISS, my_slot(), int(m.net_id)])


## A lunge into a mirror (MonsterKnock 22): the host pushes it.
func mirror_push(m: Node, dir: Vector3) -> void:
	net.send_game([T.MONSTER_KNOCK, my_slot(), int(m.net_id), NetCodec.yaw_code(atan2(-dir.x, -dir.z))])


# --- blows at players ------------------------------------------------------------------------------------------------

## A blow landed on `p` (the own player, or a host's bot): a bot bleeds here (the own player's view shows none of its
## own), and every other machine bleeds its figure (a client's report: the host relays it).
var hits_shown := 0   # tests: figures bled from PLAYER_HURT
var blow_sounds := 0  # tests: onlookers' impact sounds from PLAYER_HURT
var bot_bleeds := 0   # tests: bots bled here


func player_hurt(p: Node, by: Node = null) -> void:
	if not started or net == null or not net.active():
		return
	var slot := my_slot()
	if p.get("bot") == true:
		if not is_host():
			return
		slot = int(p.bot_slot)
		var cam := get_viewport().get_camera_3d()
		BloodEffect.spawn(p.get_parent(), p.global_position, cam.global_position if cam else p.global_position,
			RemotePlayer.BLOOD_AT * RemotePlayer.FIGURE_HEIGHT, "", figures[slot].sprite if figures.has(slot) and is_instance_valid(figures[slot]) else null)
		bot_bleeds += 1
	elif p != level.get("player"):
		return
	# Who hurt it (a player's or bot's slot, kind 1; a creature, kind 2), for the host's score rows
	var kind := 0
	var by_slot := NO_SLOT
	if by != null and is_instance_valid(by):
		if by.get("bot") == true or by.is_in_group("net_remote"):
			kind = 1
			by_slot = _slot_of(by)
		elif by.has_method("creature_type"):
			kind = 2
	net.send_game([T.PLAYER_HURT, slot, by_slot, kind])


## A blow struck at a figure on this machine (remote_player.gd take_damage): sent once its hit location is known.
func figure_hit(f: Node) -> void:
	if not _hit_queue.has(f):
		_hit_queue.append(f)


func _flush_hits() -> void:
	if is_host():
		for f: Node in figure_list():
			var used := int(f.shield_known) - int(f.stats.get("shield", 0))
			if used > 0:
				# the Shield the host's copy soaked (Spells.shield_absorb in a creature's blow) wears the too
				net.send_game([T.M2U_ATTACK, int(f.slot), -1, 0, -1, used], int(f.slot))
			f.shield_known = int(f.stats.get("shield", 0))
	if _hit_queue.is_empty():
		return
	var q := _hit_queue
	_hit_queue = []
	for f: Node in q:
		if not is_instance_valid(f):
			continue
		for h: Dictionary in f.pending_hits:
			var by: Variant = h["by"]
			if by != null and is_instance_valid(by) and by == level.get("player"):
				# U2UAttack (0x6625F): the own player's blow, applied by the victim (friendly fire on)
				net.send_game([T.U2U_ATTACK, my_slot(), int(f.slot), int(h["n"]), int(h["loc"]), 1 if h.get("heavy", false) else 0],
					int(f.slot) if is_host() else -1)   # a[5]: a critical, the victim's view jolts
				if int(h["n"]) > 0 and level.get("net_flow") != null:
					level.net_flow.own_blow(int(f.slot))   # -150 on a partner, +100 on an enemy
			elif is_host() and by != null and is_instance_valid(by) and by.get("bot") == true:
				# 8-bots: a bot's blow on a client's figure, as that bot's own U2UAttack
				_note_blow(by, int(f.slot), int(h["n"]))
				net.send_game([T.U2U_ATTACK, int(by.bot_slot), int(f.slot), int(h["n"]), int(h["loc"]), 1 if h.get("heavy", false) else 0], int(f.slot))
				var bm: Node = level.get("bot_manager")
				if int(h["n"]) > 0 and bm != null:
					bm.own_blow(int(by.bot_slot), int(f.slot))
			elif is_host() and by != null and is_instance_valid(by) and int(by.get("net_id") if by.get("net_id") != null else 0) > 0:
				# M2UAttack (0x66311): a host creature's blow, applied by the victim (with the hit location)
				var m2u := [T.M2U_ATTACK, int(f.slot), int(by.net_id), int(h["n"]), int(h["loc"])]
				var nf: Node = level.get("net_flow")
				var cs: int = nf.summon_credit(by, int(f.slot)) if nf != null else NO_SLOT
				m2u.append_array([0, cs])   # (PvP): a summon's blow names its summoner (a[6], NO_SLOT none; a[5] the Shield)
				m2u.append(1 if h.get("heavy", false) else 0)   # a[7]: a strong hit, the view jolts
				_note_blow(by, int(f.slot), int(h["n"]))
				net.send_game(m2u, int(f.slot))
		f.pending_hits.clear()


## Host: a blow on its way to a client's player, for the check of who never loses health (host_checks.gd). A friend's
## blow doesn't count with FRIENDLY FIRE off: the victim's machine drops it.
func _note_blow(by: Variant, slot: int, n: int) -> void:
	if checks == null or not is_host():
		return
	var from := -1
	if by != null and is_instance_valid(by):
		from = int(by.bot_slot) if by.get("bot") == true else (int(by.slot) if by.get("slot") != null else -1)
	if from >= 0 and level.get("net_flow") != null and level.net_flow.friends(from, slot) and not bool(net.settings.get("friendly_fire", true)):
		return
	checks.blow_sent(slot, n)


## A blow arriving for the own player.
func _own_hit(n: int, by: Node, loc: int, train_dodge: bool, heavy := false) -> void:
	var p: Node = level.get("player")
	if p == null or bool(p.get("dead")) or n <= 0:
		return
	if train_dodge:
		Character.train(p.stats, Character.DODGING)   # code (0x4284B) as in single player
	if not train_dodge and loc >= 0 and p.has_method("pvp_soak"):
		# A player's or bot's melee blow (U2UAttack; a blow carries its hit location, an arrow none) meets the Shield
		# (a creature's, M2UAttack, was soaked on the host already)
		n = p.pvp_soak(n)
		if n <= 0:
			return
	if heavy and p.has_method("heavy_hit"):
		p.heavy_hit()
	p.take_damage(n, by)
	if by != null and is_instance_valid(by):
		Sound.play(Sound.hit_id(by), p)   # the blow's impact, heard by the one it lands on
	if loc >= 0 and p.has_method("struck_at"):
		p.struck_at(loc)
	# a Fire Shield's return (0x4384E) is made on the host by the creature's own blow (monster_ai.gd), from the
	# figure's effect flags in the own record
	if loc >= 0 and p.has_method("fire_shield_burn"):
		p.fire_shield_burn(n, by)   # another player's or bot's blow burns its striker


## A lunge ran into a figure (UserKnock 21): its owner pushes itself.
func user_knock(f: Node, push_yaw: float) -> void:
	net.send_game([T.USER_KNOCK, my_slot(), int(f.slot), NetCodec.yaw_code(push_yaw)], int(f.slot) if is_host() else -1)


## UserKnock received (0x61B9D -> 0x61BD6): 0x439B8(own char, 200, angle, 20) with the player's mass 150.
static func knock_speed() -> int:
	return Combat.knockback_force(KNOCK_PUSH_F, KNOCK_PUSH_V, 150)


func _watch_own_death() -> void:
	var p: Node = level.get("player")
	if p == null:
		return
	var d := bool(p.get("dead"))
	var fl: Node = level.get("net_flags")
	if d and not _was_dead and fl != null and fl.holds_death():
		return   # the death waits for a flag request's answer, as the original's path does ([0xF224B])
	if d and not _was_dead:
		# UserDeath (0x66BFE): the others see the death set; the killer is the last blow's dealer (the score, the
		# room, the respawn)
		var killer := NO_SLOT
		var nf: Node = level.get("net_flow")
		var ud := [T.USER_DEATH, my_slot(), killer, p.global_position]
		if nf != null:
			killer = int(nf.last_by)   # the last blow's dealer (+0x2DF)
			ud[2] = killer
			if killer != NO_SLOT and str(nf.last_by_creature) != "":
				ud.append(str(nf.last_by_creature))   # (PvP): a summoner's kill names its creature
		net.send_game(ud)
		# The victim's own line (the others' come from USER_DEATH, which never reaches this figure)
		var kn := ""
		if killer != NO_SLOT and killer != my_slot() and killer < NetRules.SLOTS:
			kn = str(net.players.get(killer, {}).get("name", ""))
		p.message.emit(NetRules.death_line(kn, str(ud[4]).left(40) if ud.size() >= 5 and kn != "" else ""))
		player_died.emit(my_slot(), killer)
		if net.get("dedicated") != true and p.has_method("sex"):
			Sound.play(Sound.death_id(p.sex()))   # the own death cry (the others hear the figure's)
	_was_dead = d


# --- spells, summons, arrows, Dispel Sigil ---------------------------------------------------------------------------

## The machine that applies a spell to `target`: the host for creatures, the maintainer for players.
func is_authority(target: Node) -> bool:
	if target == null:
		return true
	if target.is_in_group("net_remote"):
		return false
	if target.get("net_mirror") == true:
		return false
	return true


## A player's spell from the wire, held to what its own record allows: the caster level is the play number, the
## magnitude no more than its range's top at that level, the duration no more than its formula's; negative values go to
## 0.
const SPELL_MAG_CAP := 10000
const SPELL_MS_CAP := 3600000


## The ranges are the spell template's own (spells.json by the spell's id), never the formulas the client sent with it;
## a spell with no magnitude block keeps its template's magnitude (0 for every such template), an id no template has
## does nothing (0, 0).
static func clamp_spell(sd: Dictionary, play: int) -> Dictionary:
	var s := sd.duplicate(true)
	s["caster_level"] = play
	var t := Spells.template(int(s.get("id", 0)) if (s.get("id") is int or s.get("id") is float) else 0)
	var top := 0
	var dtop := 0
	if not t.is_empty():
		var m: Variant = t.get("magnitude")
		if m is Dictionary and int(m.get("min", 0)) != 0:
			top = int(m.get("max", 0)) + play / maxi(int(m.get("per_levels", 1)), 1) * int(m.get("max_plus", m.get("plus_max", 0)))
		else:
			top = int(t.get("magnitude_value", 0))
		var d: Variant = t.get("duration")
		dtop = Spells.duration_ms(t, play) if d is Dictionary and int(d.get("base", 0)) != 0 else int(t.get("duration_ms", 0))
		for k: String in ["magnitude", "duration"]:
			if t.get(k) is Dictionary:
				s[k] = (t[k] as Dictionary).duplicate()
	s["magnitude_value"] = clampi(int(s.get("magnitude_value", 0)), 0, mini(maxi(top, 0), SPELL_MAG_CAP))
	s["duration_ms"] = clampi(int(s.get("duration_ms", 0)), 0, mini(maxi(dtop, 0), SPELL_MS_CAP))
	return s


static func clean_spell(s: Dictionary) -> Dictionary:
	var c := {}
	for k: String in s:
		if k != "caster" and not (s[k] is Object):
			c[k] = s[k]
	return c


## A touch or direct spell on a target this machine isn't the authority for (InternalSpell 14, 0x66161). True when
## sent (the caller doesn't apply it).
func route_direct(s: Dictionary, target: Node, by: Node) -> bool:
	if is_authority(target):
		return false
	if target.is_in_group("net_remote"):
		var to := int(target.slot)
		net.send_game([T.INTERNAL_SPELL, _slot_or(by), 0x43, to, clean_spell(s), _creature_of(by)], to if is_host() else -1)
	else:
		net.send_game([T.INTERNAL_SPELL, my_slot(), 0x12, int(target.net_id), clean_spell(s), -1])
	return true


func _slot_or(by: Node) -> int:
	var s := _slot_of(by)
	return my_slot() if s == NO_SLOT else s


func _creature_of(by: Node) -> int:
	return int(by.net_id) if by != null and by.get("net_id") != null else -1


## The own player cast a missile (UserSpell 12, 0x65F45): it flies on every machine.
func user_spell(s: Dictionary, from: Vector3, dir: Vector3, caster_level: int, by: Node = null) -> void:
	var c := clean_spell(s)
	c["caster_level"] = caster_level
	if checks != null:
		checks.cast_seen(int(by.bot_slot) if by != null and by.get("bot") == true else my_slot(), c)   # reflections (3b)
	if by != null and by.get("bot") == true:
		# 8-bots: a bot's missile flies here as its own; the clients fly copies from its figure
		net.relay_game(int(by.bot_slot), [T.USER_SPELL, int(by.bot_slot), c, from, dir])
		return
	net.send_game([T.USER_SPELL, my_slot(), c, from, dir])


## Host: a creature cast a missile (MonsterSpell 13, 0x6603F).
func monster_spell(m: Node, s: Dictionary, from: Vector3, dir: Vector3) -> void:
	if is_host() and started and int(m.net_id) > 0:
		var c := clean_spell(s)
		c["caster_level"] = int(m.ai.caster.caster_level()) if m.get("ai") != null and m.ai.caster != null else 0
		net.send_game([T.MONSTER_SPELL, int(m.net_id), c, from, dir])


func _launch_copy(by: Node, sd: Variant, from: Vector3, dir: Vector3) -> void:
	if by == null or not is_instance_valid(by) or not (sd is Dictionary):
		return
	var s: Dictionary = (sd as Dictionary).duplicate(true)
	s["caster"] = by.stats
	var lvl := int(level.play_number())
	var pr: Node = Projectile.launch(level, by, s, from, dir, lvl, func(lo: int, hi: int) -> int: return randi_range(lo, hi),
		int(s.get("caster_level", lvl)))
	if pr != null and is_instance_valid(pr):
		pr.launch_steps(1.0 / 60.0)


## Monster Summoning on a client: the host decides and makes the creature (Summon 63, request 1).
func request_summon(duration_ms: int) -> void:
	var ns: Node = level.get("net_shared")
	if ns != null:
		ns.wait_begin("summon")   # the SYNCH picture after 1 s (0x69172)
	net.send_game([T.SUMMON, 1, my_slot(), duration_ms])


func fire_arrow(from: Vector3, dir: Vector3, arrow_item: Dictionary, by: Node = null, gravity := 0.0, pvp := false) -> void:
	if by != null and by.get("bot") == true:
		net.relay_game(int(by.bot_slot), [T.FIRE_ARROW, int(by.bot_slot), from, dir, int(arrow_item.get("material", 0)), gravity, pvp])
		return   # 8-bots: as user_spell
	net.send_game([T.FIRE_ARROW, my_slot(), from, dir, int(arrow_item.get("material", 0)), gravity, pvp])


## The own arrow struck a creature and is kept (0x4A2D4: roll < 50): the host gives the item its id (ArrowHit 47 ->
## ArrowStuck 48). True when handled here (the caller doesn't recover it itself).
func arrow_hit(target: Node, arrow_item: Dictionary, roll: int) -> bool:
	if target == null or target.get("net_id") == null or int(target.net_id) == 0:
		return false
	if roll >= ArrowProjectile.RECOVER_BELOW:
		return true
	var item := arrow_item.duplicate(true)
	item["qty"] = 1
	if is_host():
		_stick(target, item, true)
	else:
		net.send_game([T.ARROW_HIT, my_slot(), 1, int(target.net_id), item])
	return true


## The arrow joins the creature's items (a stack of its material, or a new item with the host's id).
func _stick(m: Node, item: Dictionary, announce: bool) -> void:
	if announce:
		item["uid"] = Items.uid()
		net.send_game([T.ARROW_STUCK, 1, int(m.net_id), item])
	for it: Dictionary in m.carried:
		if int(it.get("type", -1)) == Items.ARROWS and int(it.get("material", -1)) == int(item.get("material", -2)):
			it["qty"] = int(it.get("qty", 1)) + 1
			return
	m.carried.append(item)


## Dispel Sigil in a network game (DispelSigil 59, 0x68A97): the same sigils go on every machine.
func dispel_sigil(at: Vector3) -> void:
	net.send_game([T.DISPEL_SIGIL, my_slot(), at])


func _dispel_at(at: Vector3) -> void:
	var sg: Node = level.get("sigils")
	if sg == null:
		return
	for id: int in sg.sigils:
		var s: Dictionary = sg.sigils[id]
		if s.get("live", false) and MonsterMath.dist2d(s["pos"], at) <= SpellCaster.SIGIL_RANGE \
				and absf((s["pos"] as Vector3).y - at.y) * 100.0 <= SpellCaster.SIGIL_RANGE_Y:
			sg.dispel_for_good(id)   # as on the caster's machine: for good in network play (0x5BDEF)
			dispelled += 1


# --- receiving --------------------------------------------------------------------------------------------------------

func _on_fast(from: int, data: PackedByteArray) -> void:
	var d := NetCodec.unpack(data)
	if d.is_empty():
		return
	match int(d["t"]):
		T.LOCAL_DATA:
			if is_host():
				if int(d["slot"]) != from:
					return   # a client speaks only for itself
				if not NetCodec.pos_ok(d["pos"]):
					return   # out of the world
				if checks != null and not checks.move_ok(from, d["pos"]):
					return   # refused (not drawn, not relayed)
				net.relay_fast(from, data)
			_apply_local(d)
		T.MONSTER_MOVE:
			if not is_host():
				_apply_creatures(d)


func _on_game(from: int, a: Array) -> void:
	if level == null or not is_instance_valid(level):
		return
	var t := int(a[0])
	if is_host() and from != my_slot():
		if t in ORIGIN_AT_1:
			if a.size() < 2:
				return
			a[1] = from
		elif t == T.SUMMON and a.size() >= 3:
			a[2] = from
		if t == T.INTERNAL_SPELL and a.size() >= 6:
			a[5] = -1   # a client never casts as a creature
		if not _places_ok(from, t, a):
			return   # a place that is no place (not finite, out of the world)
		if checks != null and not _check(from, t, a):
			return   # HOST CHECKS refused it (logged; repeated failures remove the player)
	match t:
		T.CREATURE_TABLE:
			if is_host():
				return   # only the host sends the table; a client's parts never pile up here
			if a.size() >= 2 and a[1] is Array:
				var part := int(a[2]) if a.size() >= 4 else 0
				var parts := int(a[3]) if a.size() >= 4 else 1
				if part == 0:
					_table_parts = []
				if _table_parts.size() + (a[1] as Array).size() > TABLE_MAX_ROWS:
					_table_parts = []   # more creatures than any level has: a broken stream, dropped
					return
				_table_parts.append_array(a[1])
				if part == parts - 1:
					apply_table(_table_parts)
					_table_parts = []
		T.CREATURE_SPAWN:
			_on_spawn(a)
		T.CHARACTER:
			if is_host() and from != my_slot():
				_ensure_checks()
			if is_host() and checks != null and from != my_slot() and a.size() >= 3:
				var why: String = checks.character_refusal(a[2], net.settings, true) if a[2] is Dictionary else "no character"
				if why != "":
					checks.refuse_character(from, why)   # dedicated servers
				else:
					checks.accept_character(from, a[2])   # the host's own copy
		T.STATS:
			if a.size() >= 3:
				if is_host() and checks != null and from != my_slot() and a[2] is Dictionary \
						and not bool(net.players.get(from, {}).get("bot", false)):
					a[2] = checks.clean_record(from, a[2])   # what play can change, as relayed too
				_apply_stats(int(a[1]), a[2])
				if is_host():
					net.relay_game(from, a)
		T.U2M_ATTACK:
			if is_host() and a.size() >= 5:
				var m: Node = creatures.get(int(a[2]))
				var f: Node = figures.get(int(a[1]))
				if m != null and is_instance_valid(m) and not m.dead and f != null:
					m.take_damage(clampi(int(a[3]), 0, Combat.BLOW_CLAMP), f, bool(a[4]))
					if int(a[3]) > 0:
						Sound.play(Sound.hit_id(f), m)   # a client's blow lands, heard on the host
		T.M2U_ATTACK:
			if is_host() or a.size() < 5 or int(a[1]) != my_slot():
				return   # the host's only: a client never speaks for a creature
			if a.size() >= 6 and int(a[5]) > 0:
				var p: Node = level.get("player")
				if p != null:
					p.stats["shield"] = maxi(int(p.stats.get("shield", 0)) - int(a[5]), 0)
			var cm: Node = creatures.get(int(a[2]))
			if cm != null and is_instance_valid(cm):
				if a.size() >= 7 and int(a[6]) >= 0 and int(a[6]) < NetRules.SLOTS:
					cm.set_meta("summoner_slot", int(a[6]))   # (PvP): the summoner its blow credits (net_flow.gd)
				elif cm.has_meta("summoner_slot"):
					cm.remove_meta("summoner_slot")
			_own_hit(clampi(int(a[3]), 0, 10000), cm, clampi(int(a[4]), -1, 5), true, a.size() >= 8 and int(a[7]) == 1)
		T.U2U_ATTACK:
			if a.size() >= 5:
				if is_host() and from != my_slot() and int(a[3]) > 0 and level.get("net_flow") != null \
						and not (level.net_flow.friends(from, int(a[2])) and not bool(net.settings.get("friendly_fire", true))):
					level.net_flow.server_score(from, "hit_p", level.net_flow.friends(from, int(a[2])))
				if int(a[2]) == my_slot():
					_own_hit(clampi(int(a[3]), 0, Combat.BLOW_CLAMP), figures.get(int(a[1])), clampi(int(a[4]), -1, 5), false,
						a.size() >= 6 and int(a[5]) == 1)
				elif is_host():
					_note_blow(figures.get(int(a[1])), int(a[2]), clampi(int(a[3]), 0, Combat.BLOW_CLAMP))
					net.send_game(a, int(a[2]))
					if int(a[3]) > 0 and level.has_method("note_strike"):
						level.note_strike(figures.get(int(a[1])), figures.get(int(a[2])))   # summons follow
		T.USER_KNOCK:
			if a.size() >= 4:
				if int(a[2]) == my_slot():
					var p: Node = level.get("player")
					if p != null and p.has_method("net_push"):
						p.net_push(NetCodec.yaw_rad(int(a[3])), knock_speed())
				elif is_host():
					net.send_game(a, int(a[2]))
		T.MONSTER_KNOCK:
			if is_host() and a.size() >= 4:
				var m: Node = creatures.get(int(a[2]))
				if m != null and is_instance_valid(m) and not m.dead:
					var y := NetCodec.yaw_rad(int(a[3]))
					m.push(Combat.knockback_force(KNOCK_PUSH_F, KNOCK_PUSH_V, int(m.creature.get("mass", 0))), Vector3(-sin(y), 0, -cos(y)))
		T.CREATURE_HURT:
			if not is_host() and a.size() >= 4:
				var m: Node = creatures.get(int(a[1]))
				if m != null and is_instance_valid(m) and not m.dead:
					m.stats["wounds"] = int(a[2])
					Sound.monster_sound(m, 2, true)
					if bool(a[3]):
						var cam := get_viewport().get_camera_3d()
						BloodEffect.spawn(m.get_parent(), m.global_position, cam.global_position if cam else m.global_position,
							m.BLOOD_AT * m.body_height(), "", m.sprite)
		T.MONSTER_DEATH:
			if not is_host() and a.size() >= 3:
				var m: Node = creatures.get(int(a[1]))
				if m != null and is_instance_valid(m) and not m.dead:
					m.carried = []   # no sack on a client
					m.die()
					var p: Node = level.get("player")
					if int(a[2]) == my_slot() and p != null:
						p.message.emit(m.DIES % str(m.creature.get("name", "")))   # 0x43345, the killer's line
					_kill_line(m, int(a[2]))   # 0x61E65
				creature_killed.emit(int(a[1]), int(a[2]))
		T.USER_DEATH:
			if a.size() >= 3:
				var f: Node = figures.get(int(a[1]))
				if checks != null and is_host() and from != my_slot():
					checks.died(from)   # the respawn waits for the death room
				if f != null:
					f.die()
					var p: Node = level.get("player")
					if p != null:   # 0x5F538: "%s has been slain!" with no killer, else one of the kill lines
						var ks := int(a[2])
						var kn := str(net.players.get(ks, {}).get("name", "")) if ks < NetRules.SLOTS else ""
						if a.size() >= 5 and a[4] is String and str(a[4]) != "" and (kn != "" or ks == my_slot()):
							# (PvP): a summoned creature's kill, credited to its summoner
							p.message.emit(NetRules.summon_kill_line(f.player_name, kn, str(a[4]).left(40), ks == my_slot()))
						else:
							p.message.emit(NetRules.kill_line(f.player_name, kn, ks == my_slot(), randi() % 4))
				player_died.emit(int(a[1]), int(a[2]))
				if is_host():
					net.relay_game(from, a)
		T.USER_SPELL:
			if a.size() >= 5:
				if is_host() and from != my_slot() and a[2] is Dictionary:
					a[2] = clamp_spell(a[2], int(level.play_number()))   # a client's values checked
				_launch_copy(figures.get(int(a[1])), a[2], NetCodec.vec(a[3]), NetCodec.vec(a[4], Vector3.FORWARD))
				if is_host():
					net.relay_game(from, a)
		T.MONSTER_SPELL:
			if not is_host() and a.size() >= 5:
				_launch_copy(creatures.get(int(a[1])), a[2], NetCodec.vec(a[3]), NetCodec.vec(a[4], Vector3.FORWARD))
		T.INTERNAL_SPELL:
			_on_internal(a)
		T.FIRE_ARROW:
			if a.size() >= 5:
				var f: Node = figures.get(int(a[1]))
				if f != null:
					ArrowProjectile.launch(level, f, NetCodec.vec(a[2]), NetCodec.vec(a[3], Vector3.FORWARD),
						{"material": int(a[4])}, {"visual": true, "gravity": clampf(float(a[5]), 0.0, 10.0) if a.size() >= 6 and (a[5] is float or a[5] is int) else 0.0,
						"pvp": a.size() >= 7 and a[6] is bool and bool(a[6])})
				if is_host():
					net.relay_game(from, a)
		T.ARROW_HIT:
			if is_host() and a.size() >= 5 and a[4] is Dictionary:
				var m: Node = creatures.get(int(a[3]))
				if m != null and is_instance_valid(m):
					# A plain arrow of that material, made here: nothing else of the client's item
					var item: Dictionary = Items.make(Items.ARROWS, NetCodec.num(a[4].get("material"), 0, 9), 0)
					item.erase("uid")
					item["qty"] = 1
					_stick(m, item, true)
		T.ARROW_STUCK:
			if not is_host() and a.size() >= 4 and a[3] is Dictionary:
				var m: Node = creatures.get(int(a[2]))
				if m != null and is_instance_valid(m):
					_stick(m, (a[3] as Dictionary).duplicate(true), false)
		T.DISPEL_SIGIL:
			if a.size() >= 3:
				var was := dispelled
				_dispel_at(NetCodec.vec(a[2]))
				if is_host() and from != my_slot() and level.get("net_flow") != null:
					for k in dispelled - was:
						level.net_flow.server_score(from, "dispel")
				if is_host():
					net.relay_game(from, a)
		T.SUMMON:
			_on_summon(a)
		T.PLAYER_HURT:
			if a.size() >= 2:
				if is_host() and from != my_slot() and a.size() >= 4 and level.get("net_flow") != null:
					var nfh: Node = level.net_flow
					if int(a[3]) == 1 and net.players.has(int(a[2])) and int(a[2]) != from:
						nfh.server_score(from, "hurt_p", nfh.friends(from, int(a[2])))
					elif int(a[3]) == 2:
						nfh.server_score(from, "hurt_m")
				var hf: Node = figures.get(int(a[1]))
				if hf != null and is_instance_valid(hf) and hf.has_method("bleed") and not bool(hf.dead):
					hf.bleed()
					hits_shown += 1
					# Onlookers hear the blow land. The striker's own machine played it already (the own player, or
					# the host's bot body), so only a striker drawn here as a figure sounds it.
					var by_f: Node = figures.get(int(a[2])) if a.size() >= 4 and int(a[3]) == 1 else null
					if by_f != null and is_instance_valid(by_f) and not bool(by_f.get("body_sounds")):
						Sound.play(Sound.hit_id(by_f), hf)
						blow_sounds += 1
				if is_host():
					net.relay_game(from, a)
		T.MISS:
			if is_host() and a.size() >= 3:
				var mm: Node = creatures.get(int(a[2]))
				var ff: Node = figures.get(from)
				if mm != null and is_instance_valid(mm) and not mm.dead and ff != null:
					mm.on_attacked(ff)


## A client's message through HOST CHECKS (true = use it). The places a client's message names are finite and in the
## world; a death's place that isn't is the figure's own.
func _places_ok(from: int, t: int, a: Array) -> bool:
	match t:
		T.USER_SPELL:
			return a.size() >= 5 and NetCodec.pos_ok(a[3]) and (a[4] is Vector3 and (a[4] as Vector3).is_finite())
		T.FIRE_ARROW:
			return a.size() >= 4 and NetCodec.pos_ok(a[2]) and (a[3] is Vector3 and (a[3] as Vector3).is_finite())
		T.DISPEL_SIGIL:
			return a.size() >= 3 and NetCodec.pos_ok(a[2])
		T.USER_DEATH:
			if a.size() >= 4 and not NetCodec.pos_ok(a[3]):
				var f: Node = figures.get(from)
				a[3] = (f as Node3D).global_position if f != null else Vector3.ZERO
	return true


## The body standing for `s` on the host: its own player, a bot's body, or a client's figure.
func actor_of(s: int) -> Node:
	if s == my_slot():
		return level.get("player")
	var bm: Node = level.get("bot_manager")
	if bm != null and (bm.bots as Dictionary).has(s):
		return bm.bots[s]["body"]
	return figures.get(s)


func _check(from: int, t: int, a: Array) -> bool:
	match t:
		T.U2M_ATTACK:
			if a.size() >= 5:
				return checks.blow_ok(from, creatures.get(int(a[2])), int(a[3]) if (a[3] is int or a[3] is float) else 0)
		T.U2U_ATTACK:
			if a.size() >= 5:
				return checks.blow_ok(from, actor_of(int(a[2])), int(a[3]) if (a[3] is int or a[3] is float) else 0)
		T.FIRE_ARROW:
			if a.size() >= 3 and not checks.origin_ok(from, a[2]):
				return false   # an arrow leaves from its archer
			return checks.fire_ok(from)
		T.ARROW_HIT:
			return checks.arrow_hit_ok(from)
		T.USER_KNOCK:
			if a.size() >= 4:
				return checks.knock_ok(from, actor_of(int(a[2])))   # a lunge's reach and sight
			return false
		T.MONSTER_KNOCK:
			if a.size() >= 4:
				return checks.knock_ok(from, creatures.get(int(a[2])))
			return false
		T.USER_SPELL:
			if a.size() >= 4:
				if not checks.origin_ok(from, a[3]) or not checks.cast_ok(from, a[2]):
					return false   # a missile leaves from its caster, known and paid for
				checks.cast_seen(from, a[2])
				return true
			return false
		T.INTERNAL_SPELL:
			if a.size() >= 5:
				var tg: Node = actor_of(int(a[3])) if int(a[2]) == 0x43 else creatures.get(int(a[3]))
				if a[4] is Dictionary and bool((a[4] as Dictionary).get("net_reflected", false)):
					return checks.reflect_ok(from, a[4], tg)   # a reflection of a recent cast
				return checks.touch_ok(from, tg) and checks.cast_ok(from, a[4])   # in reach and sight, known, paid for
			return false
	return true


func _on_spawn(a: Array) -> void:
	if is_host() or a.size() < 3:
		return
	if str(a[1]) == "remove":
		var m: Node = creatures.get(int(a[2]))
		creatures.erase(int(a[2]))
		_creature_interp.erase(int(a[2]))
		if m != null and is_instance_valid(m):
			m.queue_free()
			if level.has_method("_queue_retarget"):
				level._queue_retarget()
		return
	if str(a[1]) == "add" and a[2] is Dictionary and int(a[2].get("net_id", 0)) > 0 and not creatures.has(int(a[2]["net_id"])):
		var m: Node = level.mirror_creature(a[2])
		if m != null:
			_mirror(m)


func _on_internal(a: Array) -> void:
	if a.size() < 6 or not (a[4] is Dictionary):
		return
	if is_host() and int(a[5]) <= 0:
		a[4] = clamp_spell(a[4], int(level.play_number()))   # a player's spell, checked by the host
	var kind := int(a[2])
	var s: Dictionary = (a[4] as Dictionary).duplicate(true)
	var by: Node = creatures.get(int(a[5])) if int(a[5]) > 0 else figures.get(int(a[1]))
	var lvl := int(level.play_number())
	var roll := func(lo: int, hi: int) -> int: return randi_range(lo, hi)
	if kind == 0x43:
		if int(a[3]) == my_slot():
			var p: Node = level.get("player")
			if p != null:
				s["caster"] = by.stats if by != null else {}
				Projectile.affect(s, p, by, lvl, roll)
		elif is_host():
			net.send_game(a, int(a[3]))
	elif kind == 0x12 and is_host():
		var m: Node = creatures.get(int(a[3]))
		if m != null and is_instance_valid(m) and not m.dead:
			s["caster"] = by.stats if by != null else {}
			Projectile.affect(s, m, by, lvl, roll)   # code (0x66233): the host applies it to the creature


func _on_summon(a: Array) -> void:
	if a.size() < 4:
		return
	match int(a[1]):
		1:
			if not is_host():
				return
			var f: Node = figures.get(int(a[2]))
			if f == null:
				return
			var said: String = level.summon(f, NetCodec.num(a[3], 0, 3600000), func(lo: int, hi: int) -> int: return randi_range(lo, hi))
			net.send_game([T.SUMMON, 2 if said == "" else 3, int(a[2]), said], int(a[2]))
		2, 3:
			var ns: Node = level.get("net_shared")
			if ns != null and int(a[2]) == my_slot():
				ns.wait_end("summon")
			var p: Node = level.get("player")
			if int(a[2]) == my_slot() and p != null and str(a[3]) != "":
				p.message.emit(str(a[3]))   # the host's answer (denied: why)
