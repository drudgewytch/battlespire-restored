extends Node
## The player's life in a network game. Made with
## net_world.gd and net_shared.gd when a network level opens its room.
## - Score and kills (record +8 / +0xC): each player owns its own and the session's Status carries them (the original
##   broadcasts Score 3 / ChatRoom 44); the rules are net_rules.gd score_delta / kill_delta. Kill credit: the last
##   blow's dealer (+0x2DF, 0x43429): a figure's slot, cleared by a creature's or a hazard's blow (PvP: a
##   summoned creature's names its summoner, `summon_credit`).
## - Death (0x13573 / 0x135E8): no video; keys and goal items drop where the player fell (0x60297), not on a hazard
##   floor (0x603C6: lost fixes it); UserDeath and -500; after 2000 ms the in-game chat room with Dead.
## - The room's Return (0x35CCF): Going Back, then after a death the respawn at the team start (co-op: bstart; 0x5DC9B)
##   with health and spell points refilled (0x5DC05) and the inventory kept; the C key's room just closes.

const NetCodec := preload("res://scripts/net_codec.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const LevelCollision := preload("res://scripts/level_collision.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const Settings := preload("res://scripts/settings.gd")
const T := NetCodec.T
const NO_SLOT := 255
const FREE_UNITS := 256          # 0x5DC9B: a start marker with no creature or player within 256 units
const TallyScreen := preload("res://scripts/tally_screen.gd")
const BotBody := preload("res://scripts/bot_body.gd")
const BotRoster := preload("res://scripts/bot_roster.gd")
const RandomLoot := preload("res://scripts/random_loot.gd")
const Items := preload("res://scripts/items.gd")

var level: Node = null
var net: Node = null
var world: Node = null
var shared: Node = null
var last_by := NO_SLOT           # +0x2DF: the slot of the last player whose blow landed on the own player
var last_by_creature := ""       # (PvP): the summon whose blow credited last_by to its summoner, else ""
var dead_ms := -1.0              # time since the own death (the room opens at 2000 ms)
var room_reason := 0             # the in-game room's reason while it is open (0 = closed)
var dropped: Array = []          # tests: what the last death dropped, [item, holder id or -1 when lost]
var rng := RandomNumberGenerator.new()
var advancing := false           # the level end is under way on this machine
var tally: Node = null           # the tally screen while it is up
## The match (deathmatch and C rows)
var match_ms := -1.0             # time since this level's start (-1 before it); the limits and warnings read it
var warned: Array = []           # the warnings shown this level (tests)
var start_lines: Array = []      # the level-start lines shown (0x5F311)
var over_why := ""               # the host: why the match ended ("time", "points", "kills", "team_points")
var tally_ends_game := false     # the tally up is the game's last (its button leaves the session)
var _warnings: Array = []
var death_at := Vector3.ZERO     # where the own player last died (the restart search's centre, 0x5DC9B)


func setup(lv: Node, session: Node, nw: Node, ns: Node) -> void:
	level = lv
	net = session
	world = nw
	shared = ns
	name = "net_flow"
	add_to_group("net_flow")
	process_mode = Node.PROCESS_MODE_ALWAYS
	rng.randomize()
	lv.set("net_flow", self)
	nw.creature_killed.connect(_on_creature_killed)
	nw.player_died.connect(_on_player_died)
	net.game.connect(_on_game)
	net.changed.connect(_forget_departed_bots)
	net.match_clock = -1.0
	net.host_clock.connect(_on_host_clock)
	var p: Node = lv.get("player")
	if p != null:
		p.hurt.connect(_on_hurt)
	var room: Node = lv.get("chat_room")
	if room != null:
		room.done.connect(_on_room_done)


## A bot that leaves (drop-in: a person takes its slot at once) takes its kill credit with it: the last blow it dealt
## the own player no longer names that slot. Its in-flight attacks hold its freed body: no credit.
var _bot_slots := {}
func _forget_departed_bots() -> void:
	for s: int in _bot_slots.keys():
		if not BotRoster.is_bot_record(net.players.get(s)):
			_bot_slots.erase(s)
			if last_by == s:
				last_by = NO_SLOT
				last_by_creature = ""
	for s: int in net.players:
		if BotRoster.is_bot_record(net.players[s]):
			_bot_slots[s] = true


func my_slot() -> int:
	return int(net.my_slot)


func game_type() -> int:
	return int(net.settings.get("type", NetRules.Type.COOP))


func letter() -> String:
	return str(net.settings.get("letter", "N"))


## A partner (co-op) or a teammate (team): the friendly rows of the table.
func friend(slot: int) -> bool:
	return game_type() == NetRules.Type.COOP or (game_type() == NetRules.Type.TEAM
		and int(net.players.get(slot, {}).get("team", -1)) == net.my_team())


## One row of the score table for the own player.
func score_event(event: String, is_friend := true) -> void:
	if net == null or not net.active() or in_setup():
		return   # nothing counts during the match start's setup time
	var ds := NetRules.score_delta(event, game_type(), letter(), is_friend, original_ctf())
	var dk := NetRules.kill_delta(event, game_type(), letter(), is_friend)
	var tallies := {}   # the scoreboard's deaths and captures
	if event == "death":
		tallies["deaths"] = int(net.profile.get("deaths", 0)) + 1
	elif event == "capture":
		tallies["captures"] = int(net.profile.get("captures", 0)) + 1
	if ds == 0 and dk == 0 and tallies.is_empty():
		return
	tallies["score"] = int(net.profile.get("score", 0)) + ds
	tallies["kills"] = int(net.profile.get("kills", 0)) + dk
	net.set_profile(tallies)


func _on_hurt(n: int, by: Node) -> void:
	if n <= 0:
		return
	if by != null and is_instance_valid(by) and by.get("bot") == true:
		last_by = int(by.bot_slot)   # 8-bots: a bot's blow lands on the host's own player directly
		score_event("hurt_p", friend(last_by))
	elif by != null and is_instance_valid(by) and by.is_in_group("net_remote"):
		last_by = int(by.slot)
		score_event("hurt_p", friend(int(by.slot)))   # 0x432F8 / 0x4330B
	else:
		# a creature's or a hazard's blow clears the credit (0x43429); (PvP): a summon's names its summoner
		last_by = summon_credit(by, my_slot())
		last_by_creature = summon_name(by) if last_by != NO_SLOT else ""
		if by != null and is_instance_valid(by) and by.has_method("creature_type"):
			score_event("hurt_m")   # 0x42F45
		return
	last_by_creature = ""


## (PvP): a summoned creature's blow is credited to its summoner, so its kill counts as the summoner's (the kill,
## the score, the scoreboard, the kill line). The host knows the summoner from the creature (level_viewer.gd summon's
## "summoner" meta); a client's mirror carries the slot the host sent with the blow (net_world.gd M2UAttack a[6]).
## NO_SLOT (a creature's kill, as the original): not a summon, its summoner gone or the victim itself, PVP MAGIC
## original, co-op and single player.
func summon_credit(by: Node, victim: int) -> int:
	if by == null or not is_instance_valid(by) or net == null or not pvp_on("original_pvp_magic", Settings.original_pvp_magic()):
		return NO_SLOT
	var s := NO_SLOT
	if by.has_meta("summoner_slot"):
		s = int(by.get_meta("summoner_slot"))
	elif by.has_meta("summoner") and world != null:
		var who: Variant = instance_from_id(int(by.get_meta("summoner")))
		s = int(world.slot_of(who)) if who != null and is_instance_valid(who) else NO_SLOT
	if s == victim or not net.players.has(s):
		return NO_SLOT
	return s


## The creature's name for the summoner's kill line (UserDeath a[4]).
static func summon_name(by: Node) -> String:
	if by == null or not is_instance_valid(by) or not (by.get("creature") is Dictionary):
		return ""
	return str(by.creature.get("name", ""))


## The own player's blow landed on a creature (monster.gd take_damage) or on another player (net_world.gd).
func own_blow(on_player_slot := -1) -> void:
	if on_player_slot >= 0:
		if friend(on_player_slot) and not bool(net.settings.get("friendly_fire", true)):
			return   # FRIENDLY FIRE off, the blow did nothing: no score either way
		score_event("hit_p", friend(on_player_slot))   # 0x43042 / 0x43058
	else:
		score_event("hit_m")   # 0x430DB


func _on_creature_killed(_id: int, killer: int) -> void:
	if killer == my_slot():
		score_event("kill_m")   # 0x64643, +1 kill in co-op (0x66DB0)
	else:
		server_score(killer, "kill_m")


func _on_player_died(slot: int, killer: int) -> void:
	if slot == my_slot():
		_own_death()
	elif killer == my_slot():
		score_event("kill_p", friend(slot))   # 0x61C70
	if slot != my_slot() and not advancing:
		server_score(slot, "death")
	if killer != slot and killer != my_slot():
		server_score(killer, "kill_p", friends(slot, killer))


## With HOST CHECKS on (dedicated servers) the host keeps every client's score, kills, deaths and captures itself, from
## what it sees happen (a client's Status no longer sets them, net_session.gd): the same rows by the same rules as
## score_event, for that client's slot. Bots keep theirs in bot_manager.gd; the host's own player in score_event. The
## hurt rows come from the victim's PlayerHurt (who hit it); everything else the host sees itself.
var _score_dirty := false
var _score_acc := 0.0


func server_scores() -> bool:
	return net != null and net.is_host() and world != null and world.checks != null


func server_score(slot: int, event: String, is_friend := true) -> void:
	if not server_scores() or slot == my_slot() or not net.players.has(slot) or BotRoster.is_bot(net, slot) or in_setup():
		return
	var ds := NetRules.score_delta(event, game_type(), letter(), is_friend, original_ctf())
	var dk := NetRules.kill_delta(event, game_type(), letter(), is_friend)
	var r: Dictionary = net.players[slot]
	if event == "death" or event == "capture":
		var k := "deaths" if event == "death" else "captures"
		r[k] = int(r.get(k, 0)) + 1
		_score_dirty = true
	if ds == 0 and dk == 0:
		return
	r["score"] = int(r.get("score", 0)) + ds
	r["kills"] = int(r.get("kills", 0)) + dk
	_score_dirty = true


## Partners (co-op) or teammates (team): two slots on the same side.
func friends(a: int, b: int) -> bool:
	return game_type() == NetRules.Type.COOP or (game_type() == NetRules.Type.TEAM
		and int(net.players.get(a, {}).get("team", -1)) == int(net.players.get(b, {}).get("team", -2)))


# --- death and respawn ------------------------------------------------------------------------------------------------

func _own_death() -> void:
	if advancing:
		return   # the level is over (the world is stopped; nothing is dropped into a level being left)
	var p: Node = level.get("player")
	if p != null:
		death_at = (p as Node3D).global_position
	score_event("death")   # 0x66CC4, also on C rows
	drop_criticals()
	drop_class_loot(p)
	dead_ms = 0.0


## Keys, the sigil amulet and the goal items (templates 30, 31, 34-38, 41) go down where the player fell (0x60297),
## each on its own; on a hazard floor the original doesn't put them down (0x603C6: lost). Modern: they go to the
## nearest floor that isn't a hazard; Settings.original_drops keeps the loss.
func drop_criticals() -> void:
	dropped = []
	var p: Node = level.get("player")
	if p == null or level.get("world_items") == null:
		return
	var list := _criticals(p.inventory.items)
	for it: Dictionary in list:
		p.inventory.remove(it)
		_erase_nested(p.inventory.items, it)
	dropped = drop_list(list, (p as Node3D).global_position)
	if p.has_method("sync_weapon"):
		p.sync_weapon()


## Not original: in a deathmatch, team or flag game a fallen player leaves a sack by its class: a healing draught (a
## caster's: spell points) and one more thing, arrows for an archer, a random potion for a caster, a weapon or a piece
## of armour for anyone else. New items (the inventory is kept for the respawn). DEATH DROPS original
## (Settings.original_drops) leaves nothing. Returns what was dropped.
const BOWS := [8, 9, 10]
const POTION_HEALTH := 21
const POTION_SPELL_POINTS := 40


func drop_class_loot(body: Node) -> Array:
	if body == null or not competitive() or Settings.original_drops() or level.get("world_items") == null:
		return []
	var items := class_loot(body.get("stats") if body.get("stats") is Dictionary else {}, body.get("inventory"),
		int(level.play_number()), rng)
	var at: Vector3 = (body as Node3D).global_position
	if hazard_under(at):
		at = safe_spot(at)
	level.world_items.drop_sack(at, items)
	return items


## "archer" (carries a bow), "caster" (as many spell points as health, or more) or "fighter".
static func class_kind(stats: Dictionary, inv: Variant) -> String:
	if inv != null and inv.get("items") is Array:
		for it: Variant in inv.items:
			if it is Dictionary and int((it as Dictionary).get("type", -1)) in BOWS:
				return "archer"
	var sp := int(stats.get("spell_points_max", 0))
	return "caster" if sp > 0 and sp >= int(stats.get("wounds_max", 1)) else "fighter"


static func class_loot(stats: Dictionary, inv: Variant, play: int, r: RandomNumberGenerator) -> Array:
	var kind := class_kind(stats, inv)
	var gem := Items.make(RandomLoot.POTION, 0, 0)
	gem["potion"] = POTION_SPELL_POINTS if kind == "caster" else POTION_HEALTH
	var extra: Dictionary
	match kind:
		"archer":
			extra = Items.make(Items.ARROWS, Items.roll_material(play, r), 0)
			extra["qty"] = r.randi_range(8, 16)
		"caster":
			extra = RandomLoot.potion(r)
		_:
			extra = RandomLoot.make_slot(r.randi_range(3, 8), play, r, false, true)
	return [gem, extra] if not extra.is_empty() else [gem]


## The critical items `items` go down at `at`, each on its own (0x60297): the own death above, and on the host a player
## who left or was booted (0x63C46 / 0x63E5E). On a hazard floor the nearest safe one, or lost with DEATH DROPS
## original. Returns [item, holder id or -1 when lost] for each.
func drop_list(items: Array, at: Vector3) -> Array:
	var out := []
	var wi: Node = level.get("world_items")
	if wi == null:
		return out
	var hazard := hazard_under(at)
	var spot := at
	if hazard and not Settings.original_drops():
		spot = safe_spot(at)
	for it: Dictionary in items:
		if hazard and Settings.original_drops():
			out.append([it, -1])   # lost, as the original
			continue
		out.append([it, wi.drop_item(spot, it)])
	return out


static func _criticals(list: Array) -> Array:
	var out := []
	for it: Variant in list:
		if not (it is Dictionary):
			continue
		if int(it.get("type", -1)) in NetRules.CRITICAL_TYPES:
			out.append(it)
		elif (it as Dictionary).get("contents") is Array:
			out.append_array(_criticals(it["contents"]))
	return out


static func _erase_nested(list: Array, it: Dictionary) -> void:
	for i in list.size():
		if is_same(list[i], it):
			list.remove_at(i)
			return
		if list[i] is Dictionary and (list[i] as Dictionary).get("contents") is Array:
			_erase_nested(list[i]["contents"], it)


## The floor under `at` burns (the seven hazard textures, 0x418C2).
func hazard_under(at: Vector3) -> bool:
	var space: PhysicsDirectSpaceState3D = (level as Node3D).get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(at + Vector3(0, 0.3, 0), at - Vector3(0, 2.0, 0), 1)
	var hit: Dictionary = space.intersect_ray(q)
	return not hit.is_empty() and LevelCollision.is_hazard(hit["collider"], int(hit["shape"]))


## The nearest path node standing on a floor that doesn't burn (the player's own spot when it doesn't).
func safe_spot(at: Vector3) -> Vector3:
	var g: RefCounted = level.get("node_graph")
	if g == null or g.size() == 0:
		return at
	var order: Array = range(g.size())
	order.sort_custom(func(a: int, b: int) -> bool: return (g.positions[a] as Vector3).distance_squared_to(at) < (g.positions[b] as Vector3).distance_squared_to(at))
	for i: int in order.slice(0, 64):
		var pos: Vector3 = g.positions[i]
		if not hazard_under(pos + Vector3(0, 0.5, 0)):
			return pos
	return at


func competitive() -> bool:
	return NetRules.competitive(game_type(), letter())


## Every network start (0x60CA9 / 0x65267 start the time limit; 0x12C01 / 0x26C53 show the start lines): the match
## clock from 0, the warnings due for the time limit, the limit lines in deathmatch and on C rows. `drop_in`: this
## machine's player joined the running match: no match start countdown (the host's clock comes with the resync), the
## respawn shield instead.
func begin_match(drop_in := false) -> void:
	dropped_in = drop_in
	match_ms = 0.0
	warned = []
	over_why = ""
	# the time limit runs from "Fight!", not from the start of the countdown. The host's clock counts from the level
	# start; the countdown's length is added back here.
	countdown_ms = setup_ms() if competitive() and spawn_shield else 0.0
	_warnings = NetRules.warnings(int(net.settings.get("time", 0)), original_time()) if competitive() else []
	for w: Array in _warnings:
		w[0] = float(w[0]) + countdown_ms
	start_lines = NetRules.start_lines(net.settings, int(level.play_number()) if level != null and level.has_method("play_number") else 0)
	for t: String in start_lines:
		_say(t)
	setup_left = 0.0
	if competitive():
		ready_kit()
		if spawn_shield and not drop_in:
			setup_left = setup_ms()
		if drop_in:
			_clock_wait = CLOCK_WAIT_MS
		shield(setup_left > 0.0)
	pvp_magic()


## (not original): the PvP rules for this machine's player and, on the host, its bots (pvp_rules), and the PvP
## spell-point gem (level_machinery.gd pvp_magic): on in a deathmatch, team or flag game unless the host's rule is the
## original's.
func pvp_magic() -> void:
	var bodies: Array = [level.get("player")] if level != null else []
	var bm: Variant = level.get("bot_manager") if level != null else null
	if bm != null and (bm as Object).has_method("bodies"):
		bodies += bm.bodies()
	for b: Variant in bodies:
		if b is Node:
			pvp_rules(b)
	preload("res://scripts/level_machinery.gd").pvp_magic = pvp_on("original_pvp_magic", Settings.original_pvp_magic())


## A host rule's modern side in this game: a deathmatch, team or flag game and the host's `key` not original.
func pvp_on(key: String, mine: bool) -> bool:
	return competitive() and not bool(net.settings.get(key, mine))


## Bots made after the match start (their walk mesh is built first) get them from bot_manager.gd _spawn.
func pvp_rules(b: Node) -> void:
	if "pvp_sp_regen" in b:
		b.set("pvp_sp_regen", pvp_on("original_pvp_magic", Settings.original_pvp_magic()))
		if pvp_on("original_pvp_magic", Settings.original_pvp_magic()) and b.has_method("pvp_health_floor"):
			b.pvp_health_floor()   # the frailest casters' health floor (player.gd PVP_MIN_WOUNDS)
	if "pvp_shield" in b:
		b.set("pvp_shield", pvp_on("original_pvp_magic", Settings.original_pvp_magic()))
	if "pvp_bows" in b:
		b.set("pvp_bows", pvp_on("original_pvp_bows", Settings.original_pvp_bows()))


## Not original: a fresh character starts a deathmatch, team or flag game with its class kit worn and ready
## (bot_body.gd equip_best: the best weapon for its skills, armour, arrows for a bow). A character that already wears
## or holds something keeps it as it is.
func ready_kit() -> void:
	var p: Node = level.get("player")
	if p == null or net.get("dedicated") == true or p.get("inventory") == null:
		return
	var inv: RefCounted = p.inventory
	if inv.weapon != null or not (inv.worn as Dictionary).is_empty():
		return
	BotBody.equip_best(p)


## The spawn shield (player.gd) at a PvP start and each respawn. Tests turn it off (app.gd).
static var spawn_shield := true
## (follow-up): a match opens with SETUP_MS that everyone waits out, shielded whatever they do (locked); bots
## wait too (bot_manager.gd) and no score is counted. Then "Fight!".
const SETUP_MS := 30000.0   # 30 s (was 15)
const SETUP_MSG := "Prepare yourself: the match begins in 30 seconds."

## Testing ("so you're not waiting so long"): `--match-start=S` on the command line sets the match start's wait to S
## seconds (0: none, the usual respawn shield only). No menu row.
static func setup_ms() -> float:
	for a: String in preload("res://scripts/launch_args.gd").current():
		if a.begins_with("--match-start="):
			return maxf(float(a.substr(14)), 0.0) * 1000.0
	return SETUP_MS


static func setup_msg() -> String:
	var ms := setup_ms()
	return SETUP_MSG if ms == SETUP_MS else "Prepare yourself: the match begins in %d seconds." % roundi(ms / 1000.0)
const FIGHT_MSG := "Fight!"
static var setup_left := 0.0


static func in_setup() -> bool:
	return setup_left > 0.0


func shield(match_start := false) -> void:
	if not spawn_shield:
		return
	var p: Node = level.get("player")
	if p != null and p.has_method("start_spawn_shield") and net.get("dedicated") != true:
		if match_start:
			p.start_spawn_shield(setup_ms(), true, setup_msg())
		elif in_setup():   # a respawn in the match start's countdown waits out the rest of it, held
			p.start_spawn_shield(setup_left, true, setup_left_msg())
		elif _clock_wait > 0.0:
			# No attack ends it before the host's clock says, and its line waits for the clock too (both lines showed
			# on arriving in the countdown: "held here for 10 seconds", then "Prepare yourself")
			p.start_spawn_shield(p.SPAWN_SHIELD_MS, false, "", true)
			p.set("shield_wait_clock", true)
		else:
			p.start_spawn_shield()


## The countdown line with the seconds actually left (a drop-in or a respawn in the countdown).
static func setup_left_msg() -> String:
	return "Prepare yourself: the match begins in %d seconds." % maxi(ceili(setup_left / 1000.0), 1)


## A drop-in's respawn shield waits for the host's match clock (the resync) before an attack may end it, since the
## match may still be in its countdown. The wait is short: CLOCK_WAIT_MS after the level start, with no resync, the
## shield is the plain respawn one again.
const CLOCK_WAIT_MS := 4000.0
var _clock_wait := 0.0


func _clock_wait_tick(delta: float) -> void:
	if _clock_wait <= 0.0:
		return
	_clock_wait -= delta * 1000.0
	if _clock_wait <= 0.0:
		_end_clock_wait(true)


## `say`: the match is under way after all, so the held line of the respawn shield shows now.
func _end_clock_wait(say := false) -> void:
	_clock_wait = 0.0
	var p: Node = level.get("player") if level != null else null
	if p != null and "shield_wait_clock" in p:
		var waited := bool(p.shield_wait_clock)
		p.set("shield_wait_clock", false)
		if say and waited and float(p.spawn_shield_ms) > 0.0 and not bool(p.spawn_shield_locked) and not bool(p.get("bot")):
			p.message.emit(p.SPAWN_SHIELD_MSG % p.attack_key_word())


func _setup_tick(delta: float) -> void:
	if setup_left <= 0.0:
		return
	setup_left -= delta * 1000.0
	if setup_left <= 0.0:
		setup_left = 0.0
		var p: Node = level.get("player")
		if p != null and p.has_method("end_spawn_shield"):
			p.end_spawn_shield(true)
		_say(FIGHT_MSG)


## TIME LIMIT as the host chose it (one rule for every machine, fixed for the game); a session made without it (tests)
## reads this machine's setting.
func original_time() -> bool:
	return bool(net.settings.get("original_time_limit", Settings.original_time_limit()))


## FLAG GAME as the host chose it (one rule for every machine, as TIME LIMIT).
func original_ctf() -> bool:
	return bool(net.settings.get("original_ctf", Settings.original_ctf()))


## A reconnect's resync: the host's match clock; the warnings already past are dropped unsaid. A drop-in that arrives
## during the host's match start countdown waits out the rest of it, as everyone else.
func resume_match(ms: float) -> void:
	if match_ms < 0.0:
		return
	var counting: bool = dropped_in and competitive() and spawn_shield and ms < setup_ms()
	_end_clock_wait(not counting)
	# The countdown goes by the host's clock even when this machine's clock ran ahead of it
	if counting:
		setup_left = setup_ms() - ms
		var p: Node = level.get("player")
		if p != null and p.has_method("start_spawn_shield") and net.get("dedicated") != true:
			p.start_spawn_shield(setup_left, true, setup_left_msg())
	if ms <= match_ms:
		return
	match_ms = ms
	while not _warnings.is_empty() and match_ms >= float(_warnings[0][0]):
		warned.append(_warnings.pop_front()[1])


## The match start's countdown, part of match_ms but not of the time limit (begin_match).
var countdown_ms := 0.0


## The time played since "Fight!": what the time limit, its warnings and the scoreboard's time left go by.
func play_ms() -> float:
	return maxf(match_ms - countdown_ms, 0.0)


var dropped_in := false   # this machine's player joined the running match


## A person dropping into a running deathmatch or team game starts where the respawn rule puts it (its team's list,
## away from its enemies), not at a co-op team start.
func place_drop_in() -> void:
	var p: Node = level.get("player")
	if p == null or p.has_meta("absent") or not competitive():
		return
	var pos := entry_spot()
	p.respawn_at(pos)
	if level.has_method("face_marker"):
		level.face_marker(p, pos)


## Entering a running match is at a random spot, in every PvP mode. The respawn's farthest spot was the same one each
## time (the bots fight in the middle). Of the spots the respawn may take, one nobody stands at (a player still in its
## shield there too, a teammate's as well) with no living enemy within ENTRY_APART_M; none such: any nobody stands at;
## none, or the original's respawn rule: the respawn's own pick.
const ENTRY_APART_M := 10.0
func entry_spot() -> Vector3:
	if not pvp_on("original_respawn_spot", Settings.original_respawn_spot()):
		return respawn_spot()
	var p: Node = level.get("player")
	var foes := enemy_spots(my_slot(), p)
	var spots := spot_list(NetRules.respawn_list(game_type(), letter(), net.my_team()))
	if game_type() == NetRules.Type.DEATHMATCH:   # nobody's side: the match start's spots too (Blood Pit: 8 and 16 more)
		for mk: Dictionary in level.markers:
			if str(mk["kind"]) in ["bstart", "rstart"]:
				spots.append(mk["pos"])
	var free := spots.filter(func(v: Vector3) -> bool: return _free(v))
	var clear: Array = free.filter(func(v: Vector3) -> bool:
		return foes.all(func(e: Vector3) -> bool: return v.distance_to(e) >= ENTRY_APART_M))
	if clear.is_empty():
		clear = free
	return respawn_spot() if clear.is_empty() else clear[rng.randi_range(0, clear.size() - 1)]


func _say(t: String) -> void:
	if level.has_method("_on_net_message"):
		level._on_net_message(t)


## The host ends the match by its own clock, so the others' follow it (about every 2 s, with its keep-alive). A small
## difference is the way the message took; after a jump forward the past warnings go unsaid.
const CLOCK_SLACK_MS := 300.0
func _on_host_clock(ms: float) -> void:
	if net.is_host() or match_ms < 0.0 or advancing or absf(ms - match_ms) <= CLOCK_SLACK_MS:
		return
	var jump := ms - match_ms > 2000.0
	match_ms = ms
	while jump and not _warnings.is_empty() and match_ms >= float(_warnings[0][0]):
		warned.append(_warnings.pop_front()[1])


## 0x5EE01 every frame: the warnings on every machine, the limits on the host only (it then ends the level for all).
func _match_tick(delta: float) -> void:
	if match_ms < 0.0 or advancing or not net.level_live:
		return
	match_ms += delta * 1000.0
	if net.is_host():
		net.match_clock = match_ms
	while not _warnings.is_empty() and match_ms >= float(_warnings[0][0]):
		var w: Array = _warnings.pop_front()
		warned.append(w[1])
		_say(w[1])
	if net.is_host():
		var why := NetRules.limit_reached(net.players, net.settings, play_ms(), original_time(), net.team_carry)
		if why != "":
			match_over(why)


## The host ends the match (0x5EEE6 -> 0xD800, LevelAdvance with no finisher, so no +500): everyone to the tally.
func match_over(why: String) -> void:
	if advancing or not net.is_host():
		return
	over_why = why
	shared.send([T.LEVEL_ADVANCE, NO_SLOT])
	advance(NO_SLOT)


func _process(delta: float) -> void:
	_setup_tick(delta)
	_clock_wait_tick(delta)
	_match_tick(delta)
	_score_acc += delta * 1000.0
	if _score_dirty and _score_acc >= 250.0 and net != null and net.is_host():
		_score_acc = 0.0
		_score_dirty = false
		net._broadcast_table()   # the host's own tally of its clients, to everyone
	if dead_ms < 0.0:
		return
	dead_ms += delta * 1000.0
	if dead_ms >= NetRules.DEATH_ROOM_MS and room_reason == 0:
		dead_ms = -1.0
		open_room(2)   # 0x13615: status 13 Dead


## The in-game room (reasons 1 and 2 only while the own status is Ready, 0x12C85).
func open_room(why: int) -> bool:
	var room: Node = level.get("chat_room")
	if room == null or room_reason != 0 or (why == 1 and net.my_status() != NetRules.St.READY):
		return false
	room_reason = why
	close_menus()
	var pi: Node = level.get("player_input")
	if pi != null:
		pi.set_captured(false)
	room.open_game(why)
	return true


## Port bug fix: the room comes up alone. A menu left open over it (the options bar, the inventory, the spellbook...)
## kept the keys and the mouse, so after a death the room could not be used and the game stayed on it.
func close_menus() -> void:
	close_level_menus(level)


## The same for any level, single player too (level_viewer.gd show_ending).
static func close_level_menus(level: Node) -> void:
	var ob: Node = level.get("options_bar")
	if ob != null and is_instance_valid(ob) and bool(ob.get("is_open")):
		ob.close_bar()
	# The screens the bar opens over play too
	for k: String in ["more_options", "screen_size_dialog", "controls_screen"]:
		var s: Variant = level.get(k)
		if not (s is Node) or not is_instance_valid(s) or not bool(s.get("is_open")):
			continue
		if s.has_method("done"):
			s.done()
		elif not (s.has_method("exit") and s.exit()):
			s.close()   # CONTROLS keeps its screen up while two actions share a key: closed unsaved here
	var p: Node = level.get("player")
	if p == null:
		return
	for k: String in ["spell_dialogs", "spellbook_bar", "inventory_screen", "conversation", "book_screen", "stub_page", "automap_screen", "character_sheet"]:
		var w: Variant = p.get(k)
		if not (w is Node) or not is_instance_valid(w):
			continue
		var open: bool = w.is_open() if w.has_method("is_open") else bool(w.get("is_open") if w.get("is_open") != null else w.get("visible"))
		if not open:
			continue
		if w.has_method("close_map"):
			w.close_map()
		elif w.has_method("close"):
			w.close()


func _on_room_done(why: int) -> void:
	if why == 2:
		respawn()
	close_room()


func close_room() -> void:
	var room: Node = level.get("chat_room")
	if room != null and room.is_open():
		room.close_room()
	room_reason = 0
	net.set_status(NetRules.St.READY)   # 0x35BE9: back in play
	var pi: Node = level.get("player_input")
	if pi != null:
		pi.set_captured(true)


## 0x5DC9B(own, 0) + 0x5DC05: a team start (co-op bstart) with no creature or player within 256 units, health and spell
## points full, the inventory kept; the others see the figure back (PlaceRemotePlayer 37's respawn).
func respawn() -> void:
	var p: Node = level.get("player")
	if p == null:
		return
	var pos := respawn_spot()
	if not (level.get("pending_class") as Dictionary).is_empty():   # a class chosen in the room after the death
		level.apply_class(level.pending_class)
		level.pending_class = {}
	# the starts are all outside: a death in an interior leaves it, or the level stays hidden and without its floors
	var rooms: Variant = level.get("interiors")
	var was_inside: bool = rooms != null and str(rooms.zone) != "" and pos != (p as Node3D).global_position
	if was_inside:
		rooms.enter_zone("", null)
	p.respawn_at(pos)
	if was_inside:
		_settle_outside.call_deferred(p, pos)
	if level.has_method("face_marker"):
		level.face_respawn(p, pos)
		level.face_marker(p, pos)   # a modkit marker's facing (the editor's arrow)
	last_by = NO_SLOT
	last_by_creature = ""
	dead_ms = -1.0
	world._was_dead = false
	shared.send([T.RESPAWN, my_slot(), pos])
	if competitive():
		shield()


## A client's respawn as the host takes it: a finite place in the world (every mode); with HOST CHECKS on, only from a
## player the host saw die, after the death room's wait, and at a place the respawn rule could have picked (a restart
## flat, a start marker, where it fell); anywhere else the host picks the spot by the same rule (spot_for). Returns the
## place, or null to refuse.
const SPOT_NEAR_M := 3.0


func respawn_check(slot: int, pos: Variant) -> Variant:
	if not NetCodec.pos_ok(pos):
		return null
	var hc: RefCounted = world.checks if world != null else null
	if hc == null:
		return pos
	var f: Node = world.figures.get(slot)
	if f == null or not bool(f.get("dead")) or not hc.respawn_due(slot):
		hc._fail(slot, "respawn", "a respawn while alive or before the death room")
		return null
	hc.died_at.erase(slot)
	hc.spawned(slot)
	var cands: Array = restart_list()
	for mk: Dictionary in level.markers:
		if str(mk["kind"]) in ["bstart", "rstart", "dstart"]:
			cands.append(mk["pos"])
	cands.append((f as Node3D).global_position)
	for c: Vector3 in cands:
		if c.distance_to(pos) <= SPOT_NEAR_M:
			return pos
	return spot_for(slot)


## The respawn rule's spot for another player's slot (respawn_spot's, from the host's view).
func spot_for(slot: int) -> Vector3:
	var f: Node = world.figures.get(slot)
	var which := NetRules.respawn_list(game_type(), letter(), int(net.players.get(slot, {}).get("team", 0)))
	var far: Variant = away_spot(which, slot, f, rng)
	if far != null:
		return far
	if which == "restart":
		var rl := restart_list()
		if not rl.is_empty():
			return rl[rng.randi_range(0, rl.size() - 1)]
	var kind: String = {"b": "bstart", "r": "rstart"}.get(which, "bstart")
	var list: Array = (level.markers as Array).filter(func(mk: Dictionary) -> bool: return mk["kind"] == kind)
	if not list.is_empty():
		return list[rng.randi_range(0, list.size() - 1)]["pos"]
	return (f as Node3D).global_position if f != null else Vector3.ZERO


## The level's collision is only just switched on: once it is there, down onto the start's floor and facing the open way.
func _settle_outside(p: Node, pos: Vector3) -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	if is_instance_valid(p) and not p.dead:
		p.spawn_at(pos)
		if level.has_method("face_respawn"):
			level.face_respawn(p, pos)


func respawn_spot() -> Vector3:
	var p: Node = level.get("player")
	var which := NetRules.respawn_list(game_type(), letter(), net.my_team())
	var far: Variant = away_spot(which, my_slot(), p, rng)
	if far != null:
		return far
	if which == "restart":
		var rl := restart_list()
		if not rl.is_empty():   # deathmatch and team on campaign rows
			var i := NetRules.restart_pick(rl.size(), rng.randi_range(0, rl.size() - 1),
				func(k: int, radius: int) -> bool: return restart_ok(rl[k], radius))
			return rl[i]
	var kind: String = {"b": "bstart", "r": "rstart"}.get(which, "bstart")
	var list: Array = (level.markers as Array).filter(func(mk: Dictionary) -> bool: return mk["kind"] == kind)
	if list.is_empty():
		return (p as Node3D).global_position
	var start := rng.randi_range(0, list.size() - 1)
	for k in list.size():
		var mk: Dictionary = list[(start + k) % list.size()]
		if _free(mk["pos"]):
			return mk["pos"]
	return list[start]["pos"]


## The restart list (FLAD loader): every `restart` flat and a copy of every `monster1` / `monster2` marker (0x2588A /
## 0x25912), in the level's order; an interior's markers are left out (they are door destinations in the port).
func restart_list() -> Array:
	var out := []
	var meta: Variant = level.get("meta")
	if not (meta is Dictionary):
		return out
	for f: Dictionary in meta.get("flats", []):
		if f.has("zone") or not (f.get("pos") is Array):
			continue
		if str(f.get("file", "")).to_lower() in ["restart", "monster1", "monster2"]:
			var q: Array = f["pos"]
			out.append(Vector3(q[0], q[1], q[2]))
	return out


## A restart marker the search takes (0x5DC9B): within `radius` (0x1B900, the ground-plane distance) of the death,
## its floor no more than 128 below it (0x2BA21), no live creature or player within 256.
func restart_ok(at: Vector3, radius: int) -> bool:
	if MonsterMath.dist2d(at, death_at) > radius:
		return false
	if not restart_floor(at):
		return false
	return _free(at)


## A restart marker's floor: no more than 128 below it (0x2BA21).
func restart_floor(at: Vector3) -> bool:
	var space: PhysicsDirectSpaceState3D = (level as Node3D).get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(at + Vector3(0, 0.3, 0), at - Vector3(0, NetRules.RESTART_DROP / MonsterMath.U, 0), 1)
	return not space.intersect_ray(q).is_empty()


## In a deathmatch, team or flag game the respawn takes, of the slot's spots (`which`: the restart markers with a
## floor, or the team's start markers), the one farthest from its nearest living enemy (players, bots, creatures).
## null: the original's rule (co-op, the original switch, no spots).
func away_spot(which: String, slot: int, me: Node, pick_rng: RandomNumberGenerator) -> Variant:
	if not pvp_on("original_respawn_spot", Settings.original_respawn_spot()):
		return null
	var cands := spot_list(which)
	if cands.is_empty():
		return null
	var i := NetRules.farthest_spot(cands, enemy_spots(slot, me), pick_rng.randi_range(0, cands.size() - 1))
	return cands[i]


## The spots of a respawn list: the restart markers with a floor, else the team's start markers.
func spot_list(which: String) -> Array:
	var cands := []
	if which == "restart":
		cands = restart_list().filter(func(v: Vector3) -> bool: return restart_floor(v))
	if cands.is_empty():
		var kind: String = {"b": "bstart", "r": "rstart"}.get(which, "bstart")
		for mk: Dictionary in level.markers:
			if mk["kind"] == kind:
				cands.append(mk["pos"])
	return cands


## Where the living enemies of `slot` stand (on this machine): the other players' figures, the host's bots and own
## player (for a bot), and the level's creatures; a partner (co-op, the same team) is no enemy.
func enemy_spots(slot: int, me: Node) -> Array:
	var out := []
	var team := int(net.players.get(slot, {}).get("team", 0))
	var on_side := func(s: int) -> bool:
		return game_type() == NetRules.Type.COOP or (game_type() == NetRules.Type.TEAM and int(net.players.get(s, {}).get("team", -1)) == team)
	var bm: Node = level.get("bot_manager")
	var p: Node = level.get("player")
	if p != null and p != me and not bool(p.get("dead")) and not p.has_meta("absent") and not on_side.call(my_slot()):
		out.append((p as Node3D).global_position)
	if bm != null:
		for s: int in bm.bots:
			var b: Node = bm.bots[s]["body"]
			if is_instance_valid(b) and b != me and not bool(b.dead) and not on_side.call(s):
				out.append((b as Node3D).global_position)
	for s: int in world.figures:
		var f: Node = world.figures[s]
		if s == slot or (bm != null and bm.bots.has(s)) or not is_instance_valid(f) or bool(f.get("dead")) or on_side.call(s):
			continue
		out.append((f as Node3D).global_position)
	for m: Node in world._level_creatures():
		if not m.dead and int(m.get("team") if m.get("team") != null else -1) != team:
			out.append((m as Node3D).global_position)
	return out


func _free(at: Vector3) -> bool:
	for f: Node in world.figure_list():
		if not bool(f.get("dead")) and MonsterMath.dist3d(f.global_position, at) < FREE_UNITS:
			return false
	for m: Node in world._level_creatures():
		if not m.dead and MonsterMath.dist3d(m.global_position, at) < FREE_UNITS:
			return false
	return true


# --- the level end (0x268A1; LevelAdvance 54, 0x68399 / 0x628ED) ------------------------------------------------------

## The own player met the level's exit rule (level_viewer.gd advance_level): +500 (0x68417), LevelAdvance to everyone,
## then the same steps as everyone else. One player finishing moves everybody (clip 1:17:10).
func finish_level() -> void:
	if advancing or not net.level_live or game_type() == NetRules.Type.DEATHMATCH:
		return   # the level exit does nothing in deathmatch
	score_event("finish")
	shared.send([T.LEVEL_ADVANCE, my_slot()])
	advance(my_slot())


## The host takes a client's LevelAdvance only when this player may end the level here. A deathmatch has no exit
## (0x268B2: finish_level never sends one), so no client's is taken; a bot never sends one. With HOST CHECKS on
## (dedicated servers) the level must have an exit rule (play 1-6, or the beam in network play) and the player's figure
## must stand at it as the host sees it (level_scripts.gd exit_at, the same rule the player's own machine ran). Checks
## off (casual LAN games, original mode): the original's trust, as before.
func advance_ok(slot: int) -> bool:
	if advancing or not net.level_live or BotRoster.is_bot(net, slot):
		return false
	if game_type() == NetRules.Type.DEATHMATCH:
		return _refuse_advance(slot, "a deathmatch has no exit")
	if world == null or world.checks == null:
		return true
	var ls: Node = level.get("level_scripts")
	var f: Node = world.figures.get(slot)
	if ls == null or f == null or not is_instance_valid(f) or bool(f.get("dead")):
		return _refuse_advance(slot, "no figure at an exit")
	var space := (level as Node3D).get_world_3d().direct_space_state
	var ex: Array = [(f as CollisionObject3D).get_rid()] if f is CollisionObject3D else []
	for at: Vector3 in advance_spots(slot, f):
		if ls.exit_at(at, space, ex, ADVANCE_SLACK_M):
			return true
	return _refuse_advance(slot, "not at the level's exit")


## Lag tolerance (an honest lagged client is never refused at an exit): where the host saw the player in the last
## ADVANCE_LOOKBACK_MS (its figure, its last snapshot, every place the move checks took since), each tried within
## ADVANCE_SLACK_M of an exit. Places closer than 0.25 m to one already listed are skipped.
const ADVANCE_LOOKBACK_MS := 3000.0
const ADVANCE_SLACK_M := 2.0


func advance_spots(slot: int, f: Node) -> Array:
	var raw: Array = [(f as Node3D).global_position, world.last_pos.get(slot)]
	var hc: RefCounted = world.checks
	for e: Array in (hc.hist.get(slot, []) as Array):
		if float(hc.clock_ms) - float(e[0]) <= ADVANCE_LOOKBACK_MS:
			raw.append(e[1])
	var out := []
	for at: Variant in raw:
		if at is Vector3 and NetCodec.pos_ok(at) and not out.any(func(o: Vector3) -> bool: return o.distance_to(at) < 0.25):
			out.append(at)
	return out


func _refuse_advance(slot: int, why: String) -> bool:
	if world != null and world.checks != null:
		world.checks._fail(slot, "advance", why)
	return false


## Every machine (0x268A1): status Finished for the next level, then jump.smk, the tally, the advance sheet, the class
## save, the next level and its room (level_viewer.gd / app.gd). From play 7 up (and off the campaign) the tally ends
## the game instead (0x12C55: TallyWinner, then the session ends).
func advance(_finisher: int) -> void:
	if advancing:
		return
	advancing = true
	dead_ms = -1.0
	close_menus()   # an options bar open as the partner finished stayed over the tally's Done
	# The level being left stops (the menus' pause applies again): no creature, hazard or player moves through the
	# video, the tally and the sheet
	level.process_mode = Node.PROCESS_MODE_INHERIT
	var room: Node = level.get("chat_room")
	if room != null and room.is_open():
		room.close_room()
	room_reason = 0
	var p: Node = level.get("player")
	if p != null and bool(p.dead):
		p.respawn_at((p as Node3D).global_position)   # the next start refills anyway (0x5DC05); the sheet wants a player
	net.next_level()
	if competitive() or not level.can_advance(level.play_number()) or not level.in_campaign():
		tally_ends_game = true
		show_tally(end_game)   # 0x12C55: deathmatch, a C row or the last level: TallyWinner, then the session ends
		return
	level.advance_level()


## TALY00 over everything until "End the game." (or Enter), then `then`.
func show_tally(then: Callable) -> void:
	close_menus()   # one opened since the level ended
	tally = TallyScreen.new()
	tally.name = "tally"
	level.add_child(tally)
	var pi: Node = level.get("player_input")
	if pi != null:
		pi.set_captured(false)
	# The original's host collects every score before the tally (0xE000 / 0x0C00); here a score still on its way when
	# the level ended lands in the rows as it arrives. A player who leaves (its own "End the game.") keeps its row:
	# the snapshot is only ever updated, never shrunk
	var snap: Dictionary = net.players.duplicate(true)
	var names: Array = net.team_names.duplicate()
	var carry: Array = net.team_carry.duplicate()
	tally.open_tally(snap, game_type(), names, carry)
	if net.settings.get("dedicated") == true and bool(net.settings.get("drop_in", false)) and not net.is_host():
		tally.wait_for_server(float(net.settings.get("tally_s", -1)))   # the countdown, the leave button
	var team_game := game_type() == NetRules.Type.TEAM
	var live := func() -> void:
		if tally == null:
			return
		if team_game:
			# A bot that leaves now has its points carried by its team (bot_roster _carry): its row goes, or the team
			# total would count them twice
			for s: int in snap.keys():
				if BotRoster.is_bot_record(snap[s]) and not BotRoster.is_bot_record(net.players.get(s)):
					snap.erase(s)
		for s: int in net.players:
			snap[s] = (net.players[s] as Dictionary).duplicate(true)
		var now_names: Array = names
		if net.team_names.size() == 2:
			now_names = net.team_names.duplicate()
		var now_carry: Array = carry
		if net.team_carry.size() == 2:
			now_carry = net.team_carry.duplicate()
		tally.refresh(snap, now_names, now_carry)
	net.changed.connect(live)
	var was_paused := level.get_tree().paused
	level.get_tree().paused = true
	var ded: Node = level.app.get("dedicated") if level.get("app") != null else null
	if ded != null and ded.has_method("tally_seconds"):   # a dedicated server closes its own tally
		var t: WeakRef = weakref(tally)   # the timer can outlive the tally; never capture a node it frees
		level.get_tree().create_timer(ded.tally_seconds(), true, false, true).timeout.connect(func() -> void:
			var tl: Object = t.get_ref()
			if tl != null and tl == tally:
				tl.finish())
	tally.closed.connect(func() -> void:
		if net.changed.is_connected(live):
			net.changed.disconnect(live)
		level.get_tree().paused = was_paused
		tally.queue_free()
		tally = null
		then.call(), CONNECT_ONE_SHOT)


## "End the game." (0x12F91): this player leaves the session. if the session already ended under the tally (the host
## closed its own first), the level goes back to MULT00 now, without the "host closed" line.
func end_game() -> void:
	var was_active: bool = net.active()
	if was_active:
		net.leave()   # its "left" reaches the level (a level following the server no longer hears it: below)
	if (not was_active or bool(level.get("net_detached"))) and level.has_method("_on_net_ended"):
		level._on_net_ended("left")


func _on_game(from: int, a: Array) -> void:
	if a.is_empty() or level == null or not is_instance_valid(level):
		return
	match int(a[0]):
		T.LEVEL_ADVANCE:
			if net.is_host() and from != my_slot():
				if not advance_ok(from):
					return   # not this player's exit to take (logged on a dedicated server)
				server_score(from, "finish")   # its +500 (0x68417), kept by the host
				net.relay_game(from, a)
			advance(int(a[1]) if a.size() >= 2 else NO_SLOT)
		T.RESPAWN:
			if a.size() < 3:
				return
			if net.is_host() and from != my_slot():
				a[1] = from
				if not BotRoster.is_bot(net, from):
					var spot: Variant = respawn_check(from, a[2])
					if spot == null:
						return   # no respawn now, or no place
					if spot != a[2]:
						a[2] = spot
						net.send_game(a, from)   # the host's spot: the player moves there
				net.relay_game(from, a)
			elif not net.is_host() and int(a[1]) == my_slot() and NetCodec.pos_ok(a[2]):
				var me: Node = level.get("player")
				if me != null:
					(me as Node3D).global_position = a[2]   # the host chose the spot
				return
			var f: Node = world.figures.get(int(a[1]))
			if f != null:
				f.revive()
				if a[2] is Vector3:
					world.figure_respawned(int(a[1]), a[2])   # drawn again only from the new spot
