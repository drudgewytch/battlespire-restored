extends Node
## The bots of a host's network level. Made by level_viewer.gd with the other network nodes on the host of a deathmatch
## or team game. For every bot record (bot_roster.gd) it makes the body (bot_body.gd) and the brain (bot_brain.gd) at
## the start, and acts as that bot's client machine:
## - outbound: LocalData (20 Hz), STATS, USER_DEATH, RESPAWN, flag requests and captures go into the host's own receive
##   path as if they came from the bot's slot (`net.game.emit` / `net.game_fast.emit`), so the host relays them to the
##   clients and applies them on its own copy, as for a client
## - inbound: what the host sends to a bot's slot (net_session.gd `bot_inbox`) lands on the body here
## - the score rows of its own player, kept in its record (players[slot].score / kills)
## - the respawn 2 s after a death plus the bot's reaction, at the spot the player's rule gives (net_flow.gd).
## It also keeps the balance harness's counts per slot (`stats`).

const BotBody := preload("res://scripts/bot_body.gd")
const BotBrain := preload("res://scripts/bot_brain.gd")
const BotNav := preload("res://scripts/bot_nav.gd")
const BotSense := preload("res://scripts/bot_sense.gd")
const BotSkill := preload("res://scripts/bot_skill.gd")
const BotStats := preload("res://scripts/bot_stats.gd")
const Items := preload("res://scripts/items.gd")
const BotRoster := preload("res://scripts/bot_roster.gd")
const BotPersonality := preload("res://scripts/bot_personality.gd")
const NetCodec := preload("res://scripts/net_codec.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const Spells := preload("res://scripts/spells.gd")
const Projectile := preload("res://scripts/spell_projectile.gd")
const Combat := preload("res://scripts/combat.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const T := NetCodec.T
const NO_SLOT := 255
const TICK_MS := 50.0
const STATS_MS := 1000.0
const ROOM_MS := 2000.0          # 0x13573: the room opens 2 s after a death; a bot answers it after its reaction
const HIDE_STEP_MS := 250.0

var level: Node = null
var net: Node = null
var world: Node = null
var nav: RefCounted = null
var skill_name := BotSkill.DEFAULT
var skill: Dictionary = {}
var bots := {}                   # slot -> {body, brain, seq, dead_ms, last_by, death_at, stats_last, figure_ok}
var stats := {}                  # slot -> the harness's counts (bots and a driven own player)
var started := false
var drive_own := false           # the harness: the host's own player is a bot too
var own_brain: RefCounted = null
var clock_ms := 0.0
var _acc := 0.0
var _stats_acc := 0.0
var _hide_acc := 0.0
var _table_dirty := false
var _table_acc := 0.0
var _own_dead_ms := -1.0
var chat: RefCounted = null      # bot_chat.gd taunts (BOT CHAT option)
var personas := {}               # slot -> profile name, drawn before the bodies are made
var trace_ms := 0.0              # the harness's "trace": a BOTTRACE line per bot this often (0 none)
var _trace_acc := 0.0
var log_stuck := false           # the harness: a BOTSTUCK line per stuck event (bot_brain.gd _watch_stuck)


func setup(lv: Node, session: Node, nw: Node) -> void:
	level = lv
	net = session
	world = nw
	name = "bot_manager"
	add_to_group("bot_manager")
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_physics_priority = -10   # the brains write intents before the bodies move
	lv.set("bot_manager", self)
	net.bot_inbox.connect(_on_inbox)
	net.changed.connect(_sync)
	nw.player_died.connect(_on_player_died)
	nw.creature_killed.connect(_on_creature_killed)
	chat = preload("res://scripts/bot_chat.gd").new()
	skill_name = BotRoster.skill_of(net.settings)
	skill = BotSkill.get_level(skill_name)
	var p: Node = lv.get("player")
	if p != null:
		p.hurt.connect(_on_own_hurt)


## StartGame placed everyone: the navigation, then a body and a brain per bot record at its start place.
func begin(places: Dictionary) -> void:
	if started:
		return
	nav = BotNav.new(level)
	await nav.ready_async()
	started = true
	var prng := RandomNumberGenerator.new()
	prng.seed = hash(["persona", net.game_seed])
	for s: int in BotRoster.bots(net):
		personas[s] = BotPersonality.pick(str(net.bot_data.get(s, {}).get("class_name", "")), prng)
	if drive_own:
		var own_cls := str((level.player as Node).stats.get("class_name", "")) if level.get("player") != null else ""
		personas[int(net.my_slot)] = BotPersonality.pick(own_cls, prng)
	for s: int in BotRoster.bots(net):
		_spawn(s, places.get(s))
	if drive_own:
		_drive_own_player()
		for s: int in personas:
			print("BOTDBG ", persona_line(s))   # the harness log only: the profiles are shown nowhere in play


func _exit_tree() -> void:
	if nav != null:
		nav.free_rids()
		# The walk mesh and its links point at each other (nav.links, links.nav), and RefCounted objects in a loop are
		# never freed: break it with the level
		if nav.get("links") != null:
			nav.links.set("nav", null)
			nav.links = null


## The debug line for a bot: slot, name, class, profile, role.
func persona_line(slot: int) -> String:
	var br: RefCounted = brain_of(slot)
	return "slot %d %s (%s): %s, %s" % [slot, str(net.players.get(slot, {}).get("name", "")),
		str(stats.get(slot, {}).get("class", net.bot_data.get(slot, {}).get("class_name", ""))),
		str(br.persona.get("name", "")) if br != null else str(personas.get(slot, "")), str(br.role) if br != null else ""]


func bodies() -> Array:
	var out := []
	for s: int in bots:
		var b: Node = bots[s]["body"]
		if is_instance_valid(b):
			out.append(b)
	return out


func body_of(slot: int) -> Node:
	return bots[slot]["body"] if bots.has(slot) else null


func _spawn(slot: int, place: Variant, spot: Variant = null) -> void:
	var data: Dictionary = net.bot_data.get(slot, {})
	if data.is_empty():
		return
	var carry: Dictionary = (data["carry"] as Dictionary).duplicate(true)
	var at: Variant = spot if spot != null else level.net_start_spot(place)
	if at == null:
		at = (level.player as Node3D).global_position if level.get("player") != null else Vector3.ZERO
	var team := int(net.players[slot].get("team", 0))
	var b: Node = BotBody.make(level, carry, slot, at, team)
	if level.has_method("face_marker"):
		level.face_marker(b, at)   # a modkit start's facing (the editor's arrow); none: as before
	b.collision_mask |= b.PLAYER_LAYER   # bots bump into the host's own player as people do
	var hp: Node = level.get("player")
	if hp is CollisionObject3D:
		(hp as CollisionObject3D).collision_mask |= b.PLAYER_LAYER   # and the host's player into the bots' bodies (their figures aren't solid)
	b.caster.caster_level = int(level.play_number())   # +0x176 := play number in network play
	b.caster.level_number = int(level.play_number())
	b.hurt.connect(_on_bot_hurt.bind(slot))
	ranged_book(b)
	var nf: Node = level.get("net_flow")
	if nf != null and nf.has_method("pvp_rules"):
		nf.pvp_rules(b)   # the PvP rules (PVP MAGIC, PVP BOWS): set at the match start, before the bots stand
	var br: RefCounted = BotBrain.new(self, b, slot, skill, hash([slot, net.game_seed]))
	br.persona = BotPersonality.get_profile(str(personas.get(slot, "balanced")))
	br.role = role_for(slot)
	bots[slot] = {"body": b, "brain": br, "seq": 0, "dead_ms": -1.0, "last_by": NO_SLOT, "death_at": at,
		"stats_last": {}, "figure_ok": false}
	_new_stats(slot, str(data.get("class_name", "")), int(data.get("budget", 0)), team)
	_send_stats(slot, true)


func _new_stats(slot: int, cls: String, budget: int, team: int) -> void:
	stats[slot] = {"name": str(net.players.get(slot, {}).get("name", "")), "class": cls, "budget": budget, "team": team,
		"dealt": {}, "hits": {}, "shots": 0, "taken": 0, "kills": 0, "deaths": 0, "creature_kills": 0, "hidden_ms": 0.0, "alive_ms": 0.0,
		"captures": 0, "returns": 0, "steals": 0, "picked": {}, "picked_at": {}, "picked_respawned": 0, "death_by": {}, "last_src": ""}


## A harmful touch spell can't be aimed at a player (the touch takes a creature under the crosshair only), so the bot
## does what a person does in the spellbook bar: cycles its delivery to At Range (Spells.cycle_delivery).
static func ranged_book(b: Node) -> void:
	for id: int in b.caster.book:
		var t: Dictionary = b.caster.book[id]
		if int(t.get("delivery_rule", 0)) & Spells.RULE_HARMFUL and int(t.get("delivery", 0)) == Spells.TOUCH:
			for i in 5:
				if int(t["delivery"]) == Spells.AT_RANGE:
					break
				Spells.cycle_delivery(t)


## The harness: the host's own player played by a brain too (its network side is the host's own).
func _drive_own_player() -> void:
	var p: Node = level.player
	var pi: Node = level.get("player_input")
	if pi != null:
		pi.set_physics_process(false)
		pi.set_process_unhandled_input(false)
	own_brain = BotBrain.new(self, p, int(net.my_slot), skill, hash([net.my_slot, net.game_seed]))
	own_brain.persona = BotPersonality.get_profile(str(personas.get(int(net.my_slot), "balanced")))
	own_brain.role = role_for(int(net.my_slot))   # as _spawn's bots (it played "fight" until its first respawn)
	ranged_book(p)
	BotBody.equip_best(p)
	if not stats.has(int(net.my_slot)):
		_new_stats(int(net.my_slot), str(p.stats.get("class_name", "")), int(net.settings.get("points", 0)), int(net.my_team()))


## A bot record went (the host's table): its body goes. A bot record with no body (the refill, mid-match) gets one at a
## free start spot (the respawn rule's choice), shielded as a respawn.
func _sync() -> void:
	var gone := []
	for s: int in bots.keys():
		if not net.players.has(s) or not BotRoster.is_bot(net, s):
			var b: Node = bots[s]["body"]
			_decide_queue.erase(bots[s]["brain"])   # a bot leaving mid-match takes no more decisions
			bots.erase(s)
			gone.append(s)
			if is_instance_valid(b):
				b.queue_free()
	for s: int in bots:
		if gone.has(int(bots[s]["last_by"])):   # a bot that left takes its kill credit with it
			bots[s]["last_by"] = NO_SLOT
			bots[s]["last_by_creature"] = ""
	if not started or not net.is_host():
		return
	for s: int in BotRoster.bots(net):
		if not bots.has(s) and net.bot_data.has(s):
			var prng := RandomNumberGenerator.new()
			prng.seed = hash(["persona", net.game_seed, s])
			personas[s] = BotPersonality.pick(str(net.bot_data[s].get("class_name", "")), prng)
			var at := respawn_spot(int(net.players[s].get("team", 0)), Vector3.ZERO, null, s)   # its own slot: its team's enemies
			_spawn(s, null, at)
			var nf: Node = level.get("net_flow")
			if bots.has(s) and NetFlowScript.spawn_shield and nf != null and nf.competitive():
				bots[s]["body"].start_spawn_shield()


# --- the frame -------------------------------------------------------------------------------------------------------

const NetFlowScript := preload("res://scripts/net_flow.gd")


## A decision (perceive + decide, a route plan included) costs about 1 ms; at most this many bots make one in a physics
## frame, the rest the next frame (bot_brain.gd tick).
const DECISIONS_PER_FRAME := 2
var _decisions_left := DECISIONS_PER_FRAME


## Decisions made in drawn frames, not physics frames: a physics frame that also carried 1-5 ms of decisions was drawn
## late, every third or fourth frame, and the view felt like 60 fps. At least one a frame, more while they take under
## DECIDE_BUDGET_US; tests that tick brains by hand turn it off.
static var defer_decisions := true
const DECIDE_BUDGET_US := 400
var _decide_queue: Array = []


func queue_decision(brain: Object) -> void:
	if not _decide_queue.has(brain):
		_decide_queue.append(brain)


func run_decisions() -> void:
	var t0 := Time.get_ticks_usec()
	while not _decide_queue.is_empty():
		var b: Object = _decide_queue.pop_front()
		if is_instance_valid(b):
			b.run_decision()
		if Time.get_ticks_usec() - t0 >= DECIDE_BUDGET_US:
			break


func take_decision() -> bool:
	if _decisions_left <= 0:
		return false
	_decisions_left -= 1
	return true


func _physics_process(delta: float) -> void:
	if not started:
		return
	_decisions_left = DECISIONS_PER_FRAME
	for s: int in bots:
		var e: Dictionary = bots[s]
		var b: Node = e["body"]
		if not is_instance_valid(b):
			continue
		if not e["figure_ok"]:
			var f: Node = world.figures.get(s)
			if f != null and is_instance_valid(f):
				if b.has_method("pass_through"):
					b.pass_through(f)   # its own figure stands where it does; dropped when the figure goes
				else:
					b.add_collision_exception_with(f)
				e["figure_ok"] = true
		if NetFlowScript.in_setup():   # bots wait out the match start too, shielded
			if float(b.spawn_shield_ms) <= 0.0:
				b.start_spawn_shield(NetFlowScript.setup_left, true)
			b.intents = {}
			continue
		if bool(b.spawn_shield_locked):
			b.end_spawn_shield(true)
		e["brain"].tick(delta)
	if own_brain != null and is_instance_valid(level.player):
		own_brain.tick(delta)


func _process(delta: float) -> void:
	if started:
		run_decisions()
	if not started or not net.active():
		return
	var ms := delta * 1000.0
	clock_ms += ms
	_acc += ms
	var send := _acc >= TICK_MS
	if send:
		_acc = fmod(_acc, TICK_MS) if _acc < 4.0 * TICK_MS else 0.0
	_stats_acc += ms
	var stats_due := _stats_acc >= STATS_MS
	if stats_due:
		_stats_acc = 0.0
	for s: int in bots.keys():
		var e: Dictionary = bots[s]
		var b: Node = e["body"]
		if not is_instance_valid(b):
			continue
		if send and net.level_live:
			e["seq"] = int(e["seq"]) + 1
			net.game_fast.emit(s, NetCodec.pack_local(s, int(e["seq"]), int(clock_ms), b.global_position,
				b.global_rotation.y, NetCodec.state_word(b)))
		if stats_due:
			_send_stats(s, false)
		_watch_death(s, e, ms)
	if own_brain != null:
		_own_respawn(ms)
	if trace_ms > 0.0:
		_trace_acc += ms
		if _trace_acc >= trace_ms:
			_trace_acc = 0.0
			for s: int in personas:
				var br: RefCounted = brain_of(s)
				if br == null:
					continue
				var fl: Node = flags_node()
				print("BOTTRACE %.0f slot %d team %d %s at %s goal %s %s ride %s %s carry %s flags %s" % [clock_ms / 1000.0, s, team_of(s), br.role,
					(br.body as Node3D).global_position.snapped(Vector3(0.1, 0.1, 0.1)), str(br.goal.get("kind", "")),
					str((br.goal.get("pos", Vector3.ZERO) as Vector3).snapped(Vector3(0.1, 0.1, 0.1))),
					str(br.ride.L.get("kind", "")) + str(br.ride.L.get("id", "")) if br.ride else "-", str(br.ride.phase) if br.ride else "",
					str(fl.carriers()) if fl else "", str(fl.homes()) if fl else ""])
	_hide_acc += ms
	if _hide_acc >= HIDE_STEP_MS:
		_hide_tick(_hide_acc)
		_hide_acc = 0.0
	_table_acc += ms
	if _table_dirty and _table_acc >= 500.0:
		_table_acc = 0.0
		_table_dirty = false
		net._broadcast_table()


func _send_stats(slot: int, force: bool) -> void:
	var e: Dictionary = bots[slot]
	var r: Dictionary = world.own_record(e["body"])
	if r.is_empty() or (not force and r == e["stats_last"]) or not net.level_live:
		return
	e["stats_last"] = r
	net.game.emit(slot, [T.STATS, slot, r])


func _watch_death(slot: int, e: Dictionary, ms: float) -> void:
	var b: Node = e["body"]
	if bool(b.dead):
		if float(e["dead_ms"]) < 0.0:
			e["dead_ms"] = 0.0
			e["death_at"] = b.global_position
			var ud := [T.USER_DEATH, slot, int(e["last_by"]), b.global_position]   # UserDeath (0x66BFE)
			if int(e["last_by"]) != NO_SLOT and str(e.get("last_by_creature", "")) != "":
				ud.append(str(e["last_by_creature"]))   # (PvP): a summoner's kill names its creature
			net.game.emit(slot, ud)
			var nf: Node = level.get("net_flow")
			if nf != null and nf.has_method("drop_class_loot"):
				nf.drop_class_loot(b)   # a fallen bot leaves its class's sack too
		else:
			e["dead_ms"] = float(e["dead_ms"]) + ms
			if float(e["dead_ms"]) >= ROOM_MS + float(skill["reaction_ms"]):
				_respawn(slot, e)
	elif float(e["dead_ms"]) >= 0.0:
		e["dead_ms"] = -1.0


func _respawn(slot: int, e: Dictionary) -> void:
	var b: Node = e["body"]
	var pos := respawn_spot(int(net.players.get(slot, {}).get("team", 0)), e["death_at"], b)
	b.respawn_at(pos)
	if level.has_method("face_marker"):
		level.face_marker(b, pos)   # a modkit marker's facing; none: the heading stays
	var nf: Node = level.get("net_flow")
	if NetFlowScript.spawn_shield and nf != null and nf.competitive():
		b.start_spawn_shield()   # a respawned bot is shielded and held too (an attack frees it)
	e["dead_ms"] = -1.0
	e["last_by"] = NO_SLOT
	e["last_by_creature"] = ""
	e["brain"].respawned()
	net.game.emit(slot, [T.RESPAWN, slot, pos])   # the figure stands again on every machine


## The harness's own player: the room's Return pressed for it after the same delay.
func _own_respawn(ms: float) -> void:
	var p: Node = level.player
	var nf: Node = level.get("net_flow")
	if not bool(p.dead) or nf == null:
		_own_dead_ms = -1.0
		return
	_own_dead_ms = maxf(_own_dead_ms, 0.0) + ms
	if _own_dead_ms >= ROOM_MS + float(skill["reaction_ms"]) + 100.0:
		_own_dead_ms = -1.0
		nf.close_room()
		nf.respawn()
		own_brain.respawned()


var _spot_rng := RandomNumberGenerator.new()


## net_flow.gd respawn_spot's rule for a bot: its team's list, the restart search round its death place.
## `slot`: whose spot (a bot with no body yet, the mid-match refill, names it; else the body's own slot).
func respawn_spot(team: int, death_at: Vector3, b: Node, slot := -1) -> Vector3:
	var nf: Node = level.get("net_flow")
	var type := int(net.settings.get("type", NetRules.Type.DEATHMATCH))
	var letter := str(net.settings.get("letter", "N"))
	var which := NetRules.respawn_list(type, letter, team)
	_spot_rng.seed = randi()   # the global seed's (the harness and tests pin it)
	var far: Variant = nf.away_spot(which, slot if slot >= 0 else slot_of(b), b, _spot_rng) if nf != null else null
	if far != null:
		return far   # the spot farthest from its enemies
	if nf != null and which == "restart":
		var rl: Array = nf.restart_list()
		if not rl.is_empty():
			var keep: Vector3 = nf.death_at
			nf.death_at = death_at
			var i := NetRules.restart_pick(rl.size(), randi_range(0, rl.size() - 1),
				func(k: int, radius: int) -> bool: return nf.restart_ok(rl[k], radius) and _free_of_bots(rl[k], b))
			nf.death_at = keep
			return rl[i]
	var kind: String = {"b": "bstart", "r": "rstart"}.get(which, "bstart")
	var list: Array = (level.markers as Array).filter(func(mk: Dictionary) -> bool: return mk["kind"] == kind)
	if list.is_empty():
		var own: Node3D = (b if b != null else level.get("player")) as Node3D   # a new bot (no body yet): the host's place
		return own.global_position if own != null else Vector3.ZERO
	var start := randi_range(0, list.size() - 1)
	for k in list.size():
		var mk: Dictionary = list[(start + k) % list.size()]
		if (nf == null or nf._free(mk["pos"])) and _free_of_bots(mk["pos"], b):
			return mk["pos"]
	return list[start]["pos"]


func _free_of_bots(at: Vector3, me: Node) -> bool:
	for o: Node in bodies():
		if o != me and not bool(o.dead) and MonsterMath.dist3d(o.global_position, at) < 256:
			return false
	var p: Node = level.get("player")
	return p == null or p == me or bool(p.dead) or MonsterMath.dist3d(p.global_position, at) >= 256


# --- who is who ------------------------------------------------------------------------------------------------------

func team_of(slot: int) -> int:
	return int(net.players.get(slot, {}).get("team", 0))


func friend(a: int, b: int) -> bool:
	var type := int(net.settings.get("type", NetRules.Type.DEATHMATCH))
	return type == NetRules.Type.COOP or (type == NetRules.Type.TEAM and team_of(a) == team_of(b))


## The actors a bot in `slot` fights: the other players (the host's own, other bots' bodies, the clients' figures)
## not on its team, and creatures within 10 m. A respawn-shielded player or bot is left out (BotSense.shielded); a
## client's figure under its shield carries the invisible bit (net_codec.gd), which BotSense.can_see honours.
func enemies_of(slot: int) -> Array:
	var out := []
	var me: Node = body_of(slot) if slot != int(net.my_slot) else level.player
	var my := int(net.my_slot)
	var p: Node = level.get("player")
	# a dedicated or spectating host's own player sits out (level_viewer.make_absent): nobody's enemy
	if p != null and slot != my and not friend(slot, my) and BotSense.alive(p) and not BotSense.shielded(p) and not p.has_meta("absent"):
		out.append(p)
	for s: int in bots:
		if s != slot and not friend(slot, s) and BotSense.alive(bots[s]["body"]) and not BotSense.shielded(bots[s]["body"]):
			out.append(bots[s]["body"])
	for s: int in world.figures:
		if bots.has(s) or s == slot or friend(slot, s):
			continue
		var f: Node = world.figures[s]
		if BotSense.alive(f) and f.visible:
			out.append(f)
	if me != null:
		var root: Node = level.get("monsters_root")
		if root != null:
			for m: Node in root.get_children():
				if "ai" in m and not m.dead and int(m.get("team")) != team_of(slot) \
						and (m as Node3D).global_position.distance_to((me as Node3D).global_position) < 10.0:
					out.append(m)
	return out


## The slot of a player node (own player, bot body, figure) or NO_SLOT.
func slot_of(n: Variant) -> int:
	return int(world.slot_of(n))


# --- items -----------------------------------------------------------------------------------------------------------

## Every bot ran for the same best item and they met there. A bot going for an item claims it (one claim each,
## bot_brain.gd decide); the others leave it alone while the claimer lives. holder id -> slot.
var item_claims := {}


func claim(id: int, slot: int) -> void:
	item_claims[id] = slot


func release_claims(slot: int) -> void:
	for id: int in item_claims.keys():
		if int(item_claims[id]) == slot:
			item_claims.erase(id)


## The slot going for holder `id`, or -1 (none, or its bot is dead or gone).
func claimed_by(id: int) -> int:
	if not item_claims.has(id):
		return -1
	var s := int(item_claims[id])
	var b: Node = body_of(s) if s != int(net.my_slot) else level.get("player")
	if b == null or not is_instance_valid(b) or bool(b.get("dead")):
		item_claims.erase(id)
		return -1
	return s


## A wander point for the bot in `slot`: of SPREAD_TRIES random points, the one farthest from the nearest other living
## bot (or the host's player).
const SPREAD_TRIES := 4


func spread_point(rng: RandomNumberGenerator, here: Vector3, slot: int) -> Vector3:
	var others := []
	var me: Node = body_of(slot) if slot != int(net.my_slot) else level.get("player")
	for b: Node in bodies() + [level.get("player")]:
		if b != null and is_instance_valid(b) and b != me and not bool(b.get("dead")) and not b.has_meta("absent"):
			others.append((b as Node3D).global_position)
	var best: Vector3 = nav.random_point(rng, here)
	if others.is_empty():
		return best
	var best_d := _nearest(best, others)
	for k in SPREAD_TRIES - 1:
		var q: Vector3 = nav.random_point(rng, here)
		var d := _nearest(q, others)
		if d > best_d:
			best = q
			best_d = d
	return best


static func _nearest(at: Vector3, list: Array) -> float:
	var d := INF
	for v: Vector3 in list:
		d = minf(d, at.distance_to(v))
	return d


## The level's item holders a person could walk to: [{id, pos, items}] with something in them.
func item_spots() -> Array:
	var out := []
	var wi: Node = level.get("world_items")
	if wi == null:
		return out
	for id: int in wi.holders:
		var h: Dictionary = wi.holders[id]
		if (h["items"] as Array).is_empty() or str(h.get("zone", "")) != "":
			continue
		out.append({"id": id, "pos": h["pos"], "items": h["items"]})
	return out


## The bot takes what it can carry from holder `id` (the host's own pick path: the others hear PickItem granted).
func take_holder(slot: int, id: int) -> void:
	var wi: Node = level.get("world_items")
	var ns: Node = level.get("net_shared")
	var b: Node = body_of(slot) if slot != int(net.my_slot) else level.player
	if wi == null or b == null or not wi.holders.has(id):
		return
	# the host's own player played by a brain (the harness) takes them the same way: its person's path (wi.use) opens
	# the loot or inventory screen on the host, and a player with a screen open stands still
	var at: Vector3 = wi.holders[id]["pos"]
	for it: Dictionary in (wi.holders[id]["items"] as Array).duplicate():
		var uid := int(it.get("uid", -1))
		var taken: Dictionary = wi.take_uid(uid)
		if taken.is_empty():
			continue
		if str(b.inventory.add(taken)) != "":
			wi.put_item(taken, id)
			continue
		_count_pick(slot, taken, ns != null and ns.came_back.has(uid), at)
		if ns != null and ns.started:
			ns.known = wi.world_map()
			ns.send([T.PICK_ITEM, slot, 1, uid, taken])   # 0x67956: the host's grant, to the clients
			ns._said_take(slot, taken)
	BotBody.equip_best(b)


## The harness's pickup counts: by kind, and how many were items that had come back (net_shared.gd respawn).
func _count_pick(slot: int, it: Dictionary, came_back: bool, at: Vector3) -> void:
	if not stats.has(slot):
		return
	var k := pick_kind(it)
	var pk: Dictionary = stats[slot]["picked"]
	pk[k] = int(pk.get(k, 0)) + 1
	var pa: Dictionary = stats[slot]["picked_at"]
	var where := "%.1f,%.1f,%.1f %s" % [at.x, at.y, at.z, str(it.get("name", k))]
	pa[where] = int(pa.get(where, 0)) + 1
	if came_back:
		stats[slot]["picked_respawned"] = int(stats[slot]["picked_respawned"]) + 1


static func pick_kind(it: Dictionary) -> String:
	var t := int(it.get("type", -1))
	if t == 15:
		return "potion"
	if t == Items.ARROWS:
		return "arrows"
	if Items.is_weapon(it):
		return "bow" if t in [8, 9, 10] else "weapon"
	if t in Items.ARMOUR_SLOTS:
		return "armour"
	return "other"


# --- messages to a bot's slot (net_session.gd bot_inbox) -------------------------------------------------------------

func _on_inbox(slot: int, msg: Array) -> void:
	if not bots.has(slot) or msg.is_empty():
		return
	var b: Node = bots[slot]["body"]
	if not is_instance_valid(b):
		return
	match int(msg[0]):
		T.U2U_ATTACK:
			if msg.size() >= 5 and int(msg[2]) == slot and not bool(b.dead):
				var by: Node = _actor(int(msg[1]))
				BotStats.source = "melee"
				var n := clampi(int(msg[3]), 0, Combat.BLOW_CLAMP)
				if int(msg[4]) >= 0:
					n = b.pvp_soak(n)   # a melee blow (with its hit location; an arrow has none) meets the Shield
				if n > 0:
					b.take_damage(n, by)
					if int(msg[4]) >= 0:
						b.struck_at(clampi(int(msg[4]), 0, 5))
						b.fire_shield_burn(n, by)   # the striker's figure burns
		T.M2U_ATTACK:
			if msg.size() >= 5 and not bool(b.dead):
				if msg.size() >= 6 and int(msg[5]) > 0:
					b.stats["shield"] = maxi(int(b.stats.get("shield", 0)) - int(msg[5]), 0)
				var m: Node = world.creatures.get(int(msg[2]))
				if int(msg[3]) > 0:
					b.take_damage(clampi(int(msg[3]), 0, 10000), m)
		T.INTERNAL_SPELL:
			if msg.size() >= 6 and msg[4] is Dictionary and int(msg[2]) == 0x43 and int(msg[3]) == slot:
				var by: Node = world.creatures.get(int(msg[5])) if int(msg[5]) > 0 else _actor(int(msg[1]))
				var s: Dictionary = (msg[4] as Dictionary).duplicate(true)
				s["caster"] = by.stats if by != null else {}
				Projectile.affect(s, b, by, int(level.play_number()), func(lo: int, hi: int) -> int: return randi_range(lo, hi))
		T.USER_KNOCK:
			if msg.size() >= 4 and int(msg[2]) == slot:
				b.net_push(NetCodec.yaw_rad(int(msg[3])), world.knock_speed())
		T.CAPTURE_FLAG:
			bots[slot]["brain"].flag_answer(msg)


## The brain playing `slot` (a bot's, or the harness's own player's), or null.
func brain_of(slot: int) -> RefCounted:
	if bots.has(slot):
		return bots[slot]["brain"]
	return own_brain if slot == int(net.my_slot) else null


func _actor(slot: int) -> Node:
	if slot == int(net.my_slot):
		return level.get("player")
	if bots.has(slot):
		return bots[slot]["body"]
	return world.figures.get(slot)


# --- score and counts ------------------------------------------------------------------------------------------------

## One score row for the bot in `slot` (net_flow.gd score_event for a person).
func score(slot: int, event: String, is_friend := true) -> void:
	if not net.players.has(slot) or not BotRoster.is_bot(net, slot):
		return
	# as a person's score, nothing counts in the countdown or once this level's match is over. The old map runs on a
	# moment after the next game is hosted, and its bots' slots are the new bots' slots
	var nf: Node = level.get("net_flow") if level != null and is_instance_valid(level) else null
	if NetFlowScript.in_setup() or not net.level_live or (nf != null and bool(nf.get("advancing"))):
		return
	var type := int(net.settings.get("type", NetRules.Type.DEATHMATCH))
	var letter := str(net.settings.get("letter", "N"))
	var orig := bool(net.settings.get("original_ctf", false))
	var ds := NetRules.score_delta(event, type, letter, is_friend, orig)
	var dk := NetRules.kill_delta(event, type, letter, is_friend)
	var r: Dictionary = net.players[slot]
	if event == "death" or event == "capture":   # the scoreboard's deaths and captures
		var k := "deaths" if event == "death" else "captures"
		r[k] = int(r.get(k, 0)) + 1
		_table_dirty = true
	if ds == 0 and dk == 0:
		return
	r["score"] = int(r.get("score", 0)) + ds
	r["kills"] = int(r.get("kills", 0)) + dk
	_table_dirty = true


## A bot's blow landed on a creature (-1) or on a player's figure (net_world.gd).
func own_blow(slot: int, on_slot: int) -> void:
	if on_slot >= 0:
		if friend(slot, on_slot) and not bool(net.settings.get("friendly_fire", true)):
			return   # FRIENDLY FIRE off, no score for a blow that did nothing
		score(slot, "hit_p", friend(slot, on_slot))
	else:
		score(slot, "hit_m")


func _on_bot_hurt(n: int, by: Node, slot: int) -> void:
	if n <= 0 or not bots.has(slot):
		return
	var src := BotStats.take()
	var s := slot_of(by) if by != null and is_instance_valid(by) else NO_SLOT
	if by != null and is_instance_valid(by) and (s != NO_SLOT):
		bots[slot]["last_by"] = s
		bots[slot]["last_by_creature"] = ""
		score(slot, "hurt_p", friend(slot, s))
		if s != slot and s != int(net.my_slot) and bots.has(s):
			score(s, "hit_p", friend(slot, s))   # a bot's blow on another bot's body lands here directly
		elif s == int(net.my_slot):
			var nf: Node = level.get("net_flow")
			if nf != null:
				nf.own_blow(slot)   # the host's own blow on a bot's body: its +100 / -150
	else:
		# a creature's or a hazard's blow clears the credit (0x43429); (PvP): a summon's names its summoner
		var nf: Node = level.get("net_flow")
		var cs: int = nf.summon_credit(by, slot) if nf != null else NO_SLOT
		bots[slot]["last_by"] = cs
		bots[slot]["last_by_creature"] = nf.summon_name(by) if cs != NO_SLOT else ""
		if by != null and is_instance_valid(by) and by.has_method("creature_type"):
			score(slot, "hurt_m")
	bots[slot]["brain"].hurt(by)
	_count_blow(slot, s, n, src)


## The host's own player was hurt (its score is net_flow.gd's): the counts, and its brain in the harness.
func _on_own_hurt(n: int, by: Node) -> void:
	if n <= 0:
		return
	var src := BotStats.take()
	var s := slot_of(by) if by != null and is_instance_valid(by) else NO_SLOT
	if own_brain != null:
		own_brain.hurt(by)
	_count_blow(int(net.my_slot), s, n, src)


func _count_blow(victim: int, by_slot: int, n: int, src: String) -> void:
	if stats.has(victim):
		stats[victim]["taken"] = int(stats[victim]["taken"]) + n
		stats[victim]["last_src"] = src if by_slot != NO_SLOT and by_slot != victim else "env:" + src
	if by_slot != NO_SLOT and stats.has(by_slot) and by_slot != victim:
		var d: Dictionary = stats[by_slot]["dealt"]
		d[src] = int(d.get(src, 0)) + n
		var hh: Dictionary = stats[by_slot]["hits"]
		hh[src] = int(hh.get(src, 0)) + 1
	if src.begins_with("spell:") and by_slot != NO_SLOT and by_slot != victim:
		var br := brain_of(by_slot)
		if br != null:
			br.spell_dealt(_actor(victim), n)   # the wound its own spell made, as a person sees it land


func _on_player_died(slot: int, killer: int) -> void:
	if bots.has(slot):
		score(slot, "death")
	if killer != NO_SLOT and killer != slot and bots.has(killer):
		score(killer, "kill_p", friend(slot, killer))
		if chat != null:
			chat.on_kill(self, killer, slot)
	if stats.has(slot):
		stats[slot]["deaths"] = int(stats[slot]["deaths"]) + 1
		var a: Node = _actor(slot)
		var cause := str(stats[slot].get("last_src", ""))
		var air: Variant = a.get("air_left") if a != null else null   # a person's figure has none (live server)
		if (air is int or air is float) and air == 0:
			cause = "drown"
		elif killer == NO_SLOT or killer == slot:
			cause = cause if cause.begins_with("env:") else "env:other"
		elif cause.begins_with("env:") or cause == "":
			cause = "other"
		var db: Dictionary = stats[slot]["death_by"]
		db[cause] = int(db.get(cause, 0)) + 1
		stats[slot]["last_src"] = ""
	if killer != NO_SLOT and killer != slot and stats.has(killer) and not friend(slot, killer):
		stats[killer]["kills"] = int(stats[killer]["kills"]) + 1


func _on_creature_killed(_id: int, killer: int) -> void:
	if bots.has(killer):
		score(killer, "kill_m")
	if stats.has(killer):
		stats[killer]["creature_kills"] = int(stats[killer]["creature_kills"]) + 1


## Time concealed: a player in an enemy's view and line of sight whom that enemy can't see (invisibility, Fixed-rule
## stealth), and time alive, per counted slot.
func _hide_tick(ms: float) -> void:
	for s: int in stats:
		var me: Node = _actor(s)
		if not BotSense.alive(me):
			continue
		stats[s]["alive_ms"] = float(stats[s]["alive_ms"]) + ms
		for e: Node in enemies_of(s):
			if e.has_method("creature_type"):
				continue
			if BotSense.can_see(e, me, true, int(clock_ms), false) and not BotSense.can_see(e, me, true, int(clock_ms)):
				stats[s]["hidden_ms"] = float(stats[s]["hidden_ms"]) + ms
				break


# --- capture the flag -----------------------------------------------------------------------------------------------

const USE_M := 1.6               # inside the player's 192-unit use reach (player.gd use_target)


func flags_node() -> Node:
	return level.get("net_flags")


## The bot's role on its team, by slot order among the team's bots: with two or more players on the team the first
## bot defends; with three or more the second escorts; the rest attack.
func role_for(slot: int) -> String:
	if flags_node() == null:
		return "fight"
	var t := team_of(slot)
	var mates := 0
	for s: int in net.players:
		if team_of(s) == t:
			mates += 1
	var mine := BotRoster.bots(net).filter(func(s: int) -> bool: return team_of(s) == t)
	# A cautious bot or a sniper takes the defence when the team has one (the first in slot order otherwise)
	for i in mine.size():
		if str(personas.get(mine[i], "")) in ["cautious", "sniper"]:
			mine.push_front(mine.pop_at(i))
			break
	var k := mine.find(slot)
	if mates >= 2 and k == 0:
		return "defend"
	if mates >= 3 and k == 1:
		return "escort"
	return "attack"


func _flag_pos(f: int) -> Vector3:
	return (flags_node().flags[f]["node"] as Node3D).global_position


func _base_pos(f: int) -> Vector3:
	var b: Variant = flags_node().bases[f]
	return (b as Node3D).global_position if b != null else _flag_pos(f)


## The flag goal for `brain` ({} none): carry home, steal, return the own flag, chase its carrier, guard, escort.
func ctf_goal(brain: RefCounted) -> Dictionary:
	var fl: Node = flags_node()
	if fl == null:
		return {}
	var slot: int = brain.slot
	var role := str(brain.role)
	var mine := team_of(slot)
	var enemy := 1 - mine
	var carriers: Array = fl.carriers()
	var own: Dictionary = fl.flags[mine]
	var have_theirs := int(carriers[enemy]) >= 0
	# carrying the enemy's flag: to the base named after it (NetRules.flag_click "capture")
	if int(carriers[enemy]) == slot:
		if str(own["state"]) == "home":
			return {"kind": "capture", "pos": _base_pos(enemy), "score": 95.0}
		return {"kind": "hold", "pos": _base_pos(enemy), "score": 95.0}
	# the own flag lies dropped: whoever is near (the defender always; everyone while the team holds theirs) brings it back
	if str(own["state"]) == "dropped":
		var d := (_flag_pos(mine)).distance_to((brain.body as Node3D).global_position)
		if role == "defend" or d < 25.0 or have_theirs:
			return {"kind": "return", "pos": _flag_pos(mine), "score": 90.0}
	# the own flag is carried: hunt the carrier (attackers too once the team holds theirs)
	if int(carriers[mine]) >= 0 and (role != "attack" or have_theirs):
		var c: Node = _actor(int(carriers[mine]))
		if BotSense.alive(c):
			return {"kind": "flag", "pos": (c as Node3D).global_position, "score": 80.0, "chase": int(carriers[mine])}
	match role:
		"defend":
			var home := _flag_pos(mine)
			var here: Vector3 = (brain.body as Node3D).global_position
			var gs: Vector3 = brain.guard_spot
			# a guard spot is kept until reached (no new one every decision while it walks back from afar)
			var reached: bool = gs != Vector3.INF and Vector2(here.x - gs.x, here.z - gs.z).length() < 0.9 and absf(here.y - gs.y) < 1.2
			if gs == Vector3.INF or reached:
				brain.guard_spot = guard_spot_near(home, here, brain.rng)
				brain.guard_picks += 1
			return {"kind": "guard", "pos": brain.guard_spot, "score": 40.0}
		"escort":
			if int(carriers[enemy]) >= 0:
				var c2: Node = _actor(int(carriers[enemy]))
				if BotSense.alive(c2):
					return {"kind": "escort", "pos": (c2 as Node3D).global_position, "score": 60.0}
	if int(carriers[enemy]) < 0:
		return {"kind": "flag", "pos": _flag_pos(enemy), "score": 55.0}
	return {}


## A spot for a defender to stand by its flag `home`: on the floor 1.6-5 m from it (not on or against the stand), one
## the walk from `here` gets to (a navmesh route that ends there, not the nearest point short of a stand's top); else
## else the first floor spot found, else `home` itself snapped.
func guard_spot_near(home: Vector3, here: Vector3, rng: RandomNumberGenerator) -> Vector3:
	var first := Vector3.INF   # (none reached from here, e.g. across a lift: the first floor spot by the flag)
	for k in 16:
		var a := rng.randf() * TAU
		var r := rng.randf_range(1.6, 5.0)
		var q := home + Vector3(sin(a) * r, 0, cos(a) * r)
		var s: Vector3 = nav.snap(q)
		if Vector2(s.x - q.x, s.z - q.z).length() > 0.5 or Vector2(s.x - home.x, s.z - home.z).length() < 1.5 or absf(s.y - home.y) > 1.5:
			continue
		if first == Vector3.INF:
			first = s
		if not BotBrain.reaches(nav.path(here, s), s):
			continue
		return s
	return first if first != Vector3.INF else nav.snap(home)


func flag_touch(brain: RefCounted) -> void:
	var fl: Node = flags_node()
	if fl == null:
		return
	var slot: int = brain.slot
	var b: Node = brain.body
	var here: Vector3 = (b as Node3D).global_position
	var eth: bool = int(b.stats.get("flags", 0)) & Spells.F_ETHEREAL != 0
	for kind: String in ["flag0", "flag1", "base0", "base1"]:
		var f := int(kind.right(1))
		var at := _flag_pos(f) if kind.begins_with("flag") else _base_pos(f)
		if Vector2(at.x - here.x, at.z - here.z).length() > USE_M or absf(at.y - here.y) > 2.0:
			continue
		var what := NetRules.flag_click(kind, team_of(slot), fl.carriers(), fl.homes(), slot, eth)
		if slot == int(net.my_slot) and what in ["steal", "return", "capture"]:
			# the host's own player (the harness): the person's own click (the host decides for itself, net_flags.use;
			# a message from its own slot is not a request the host takes)
			fl.use(kind, b)
			if stats.has(slot):
				stats[slot]["captures" if what == "capture" else ("steals" if what == "steal" else "returns")] += 1
			brain.goal = {}
			return
		match what:
			"steal", "return":
				if b.has_method("end_spawn_shield"):
					b.end_spawn_shield()   # a flag is taken in the open, as the own player's (net_flags.gd use)
				net.game.emit(slot, [T.CAPTURE_FLAG, slot, 0 if what == "steal" else 4, f])   # the host decides (0x63075)
				if stats.has(slot):
					stats[slot]["steals" if what == "steal" else "returns"] += 1
				brain.goal = {}
				return
			"capture":
				net.game.emit(slot, [T.CAPTURE_FLAG, slot, 3, f])   # the capturer's own message (0x4DF60)
				score(slot, "capture")
				if stats.has(slot):
					stats[slot]["captures"] += 1
				brain.goal = {}
				return
