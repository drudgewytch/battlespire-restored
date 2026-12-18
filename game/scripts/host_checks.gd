extends RefCounted
## HOST CHECKS. The original trusts what each player's own machine reports: its movement, the blows it lands, its casts
## (each machine owns its player, the authority split, kept). With the checks on, the host looks at what a client
## reports before using or relaying it, refuses what can't be true, logs it, and removes a player whose reports keep
## failing (KICK_AFTER failures within KICK_WINDOW_MS). Off by default for casual games; on for dedicated servers (HOST
## CHECKS AUTO); always off in original mode (HOST CHECKS OFF: the original's trust). The checks are generous on
## purpose (latency, jumps, lunges, knockbacks, the Teleport spell): they catch speed hacks, blows from across the room
## or through walls, damage no weapon can do and casts without spell points, not near-misses of a laggy honest player.
## - Movement (LocalData 4): horizontal distance over the last 1 s and 4 s windows against the player's fastest legal
##   speeds (walk at the character's own top speed, x SPRINT, x Running, bursts from jumps, lunges and knockbacks),
##   plus slack; a jump of more than JUMP_M in one snapshot is a teleport, fine only next to a place one can teleport
##   or respawn to (start, restart and teleporter marks, any place this player stood before: the Teleport spell's
##   marks) or just after a (re)spawn. A refused snapshot isn't drawn or relayed. A rider on a vehicle is not checked.
## - Melee (U2MAttack 17 on a host creature, U2UAttack 15 relayed to a player): the attacker's figure within REACH
##   (90 units, player_combat.gd) + latency slack of the target and in line of sight; the damage within what its
##   ready weapon type can do with a critical at its best skill and Strength (combat.gd), the backstab floor when the
##   creature hasn't noticed it, or the play 5 rule's kill.
## - Arrows (FireArrow 47 / ArrowHit 49 and the arrow's blow): a bow ready (the STATS record's weapon_type); a ranged
##   blow only for an arrow fired in the last ARROW_MS, at most one per arrow.
## - Casts (UserSpell 12, InternalSpell 14): a spell with a cost needs that many spell points in the player's last
##   record (minus what it cast since).

const Combat := preload("res://scripts/combat.gd")
const Character := preload("res://scripts/character.gd")
const Missile := preload("res://scripts/missile.gd")
const NetCodec := preload("res://scripts/net_codec.gd")
const CreatureSpecials := preload("res://scripts/creature_specials.gd")
const Spells := preload("res://scripts/spells.gd")
const T := NetCodec.T

const WALK_MS := 2.0               # the least walking limit, m/s (player_constants.gd WALK_SPEED)
const MoveSpeed := preload("res://scripts/move_speed.gd")
const SPRINT_FACTOR := 1.75        # player.gd SPRINT_FACTOR (SPRINT)
const BURST_MS := 5.0              # jumps, lunges ((Spd + 300) units/s, special_moves.gd), knockbacks
const W1_MS := 1000.0
const W4_MS := 4000.0
const SLACK_M := 1.5
const JUMP_M := 6.0                # one snapshot step longer than this is a teleport
const NEAR_M := 3.0                # a teleport lands this close to a legal destination
const CELL_M := 2.0                # visited places, kept on a 2 m grid
const SPAWN_GRACE_MS := 3000.0
const REACH_M := 0.9               # player_combat.gd REACH, 90 units
const REACH_SLACK_M := 1.8         # both figures are drawn ~100 ms late, and the target moves
const LOS_UP := [0.6, 1.2]         # the swing's own LOS height (player_combat.gd) and a higher one: either may see
const ARROW_MS := 8000.0
const ARROW_RANGE_M := 36.0        # an arrow flies 3072 units (arrow_projectile.gd MAX_RANGE), + slack
const LOS_RANGED := [0.6, 1.2, 1.8]   # an arrow's blow: the archer saw its target from one of these heights
const DAMAGE_SLACK := 2
const KICK_AFTER := 5
const KICK_WINDOW_MS := 60000.0
const SAME_KIND_MS := 2000.0       # one failure of a kind per slot counts at most this often

static var log_fn: Callable = Callable()   # a dedicated server's log

var world: Node = null             # net_world.gd
var clock_ms := 0.0
var hist := {}                     # slot -> [[t, pos]]
var visited := {}                  # slot -> {cell: true}
var spawned_at := {}               # slot -> clock_ms of its last (re)spawn or the level start
var known_sp := {}                 # slot -> spell points as of its record, minus casts since
var held_sp := {}                  # slot -> what its readied spell was paid as of its record (one cast's worth)
var arrows := {}                   # slot -> [clock_ms of each unspent fired arrow]
var fails := {}                    # slot -> [[clock_ms, kind]]
var fail_log: Array = []           # [slot, kind, detail] (tests)
var figure_stats := {}             # slot -> stats when there is no world (tests)
var kicks: Array = []              # slots removed, in order (tests)


func _init(nw: Node) -> void:
	world = nw


## Whether the checks run for this session (the host only).
static func wanted(net: Node) -> bool:
	if net == null or not net.is_host():
		return false
	var forced := int(net.get("host_checks_forced")) if net.get("host_checks_forced") != null else -1
	if forced >= 0:
		return forced == 1
	match preload("res://scripts/settings.gd").host_checks():
		"on":
			return true
		"auto":
			return net.get("dedicated") == true
	return false


func tick(delta_ms: float) -> void:
	clock_ms += delta_ms


## A catapult throws `slot` for `ms` (level_viewer.gd, from the host's run of the trigger): not checked until it has
## landed.
var thrown_until := {}


func thrown(slot: int, ms: float) -> void:
	thrown_until[slot] = clock_ms + ms + 1000.0


func spawned(slot: int) -> void:
	spawned_at[slot] = clock_ms
	hist.erase(slot)


func record(slot: int, rec: Dictionary) -> void:
	health_seen(slot, rec)
	if rec.get("sp") is int or rec.get("sp") is float:
		var ck := checked(slot)
		known_sp[slot] = clampi(int(rec["sp"]), 0, int(ck["sp_max"])) if not ck.is_empty() else int(rec["sp"])
		# The readied spell's points, paid already, are there for its cast (net_world.gd _held_cost)
		var room := maxi(int(ck["sp_max"]) - int(known_sp[slot]), 0) if not ck.is_empty() else 1 << 20
		held_sp[slot] = clampi(_int_or(rec.get("held"), 0), 0, room)


## Spends `need` from the slot's count, the readied spell's paid points first; false (nothing spent) when short.
func _spend_sp(slot: int, need: int, have: int) -> bool:
	var held := int(held_sp.get(slot, 0))
	if have + held < need:
		return false
	held_sp[slot] = 0
	known_sp[slot] = have - maxi(need - held, 0)
	return true


# --- health -------------------------------------------------------------------------------------------------------------
## Each machine applies the blows on its own player, so the host only hears of its health afterwards. A player who takes
## many landed blows worth twice its health and never reports a loss is named in the log, for whoever runs the server to
## look at: never kicked for it. Blows that may honestly cost nothing aren't counted: under a Shield, or soon after a spawn.
const UNHURT_BLOWS := 8
const UNHURT_HEALTHS := 2.0
const UNHURT_SPAN_MS := 5000.0
const UNHURT_SPAWN_MS := 30000.0   # the spawn shield and the match's set-up time
const UNHURT_AGAIN_MS := 60000.0
var health := {}                   # slot -> {wounds, max, shield, blows, damage, since} (since its last loss)
var unhurt_log: Array = []         # [slot, blows, damage] (tests)
var _unhurt_at := {}               # slot -> clock_ms it was last named


func health_seen(slot: int, rec: Dictionary) -> void:
	var w := _int_or(rec.get("wounds"), 0)
	var h: Dictionary = health.get_or_add(slot, {"wounds": w, "blows": 0, "damage": 0, "since": clock_ms})
	var shield := _int_or(rec.get("shield"), 0)
	if w < int(h["wounds"]) or shield > 0 or int(h.get("shield", 0)) > 0:
		h["blows"] = 0
		h["damage"] = 0
	h["wounds"] = w
	h["max"] = _int_or(rec.get("wounds_max"), 0)
	h["shield"] = shield


## A landed blow of `n` goes to the slot's player.
func blow_sent(slot: int, n: int) -> void:
	var h: Dictionary = health.get(slot, {})
	if h.is_empty() or n <= 0 or int(h.get("max", 0)) <= 0 or int(h.get("shield", 0)) > 0 \
			or clock_ms - float(spawned_at.get(slot, -UNHURT_SPAWN_MS)) < UNHURT_SPAWN_MS:
		return
	if int(h["blows"]) == 0:
		h["since"] = clock_ms
	h["blows"] += 1
	h["damage"] += n
	if int(h["blows"]) < UNHURT_BLOWS or float(h["damage"]) < UNHURT_HEALTHS * float(h["max"]) \
			or clock_ms - float(h["since"]) < UNHURT_SPAN_MS or clock_ms - float(_unhurt_at.get(slot, -UNHURT_AGAIN_MS)) < UNHURT_AGAIN_MS:
		return
	_unhurt_at[slot] = clock_ms
	unhurt_log.append([slot, h["blows"], h["damage"]])
	var who := str(world.net.players.get(slot, {}).get("name", "")) if world != null and world.net != null else ""
	var key: String = world.net.slot_key(slot) if world != null and world.net != null else ""
	var line := "host check: slot %d (%s, install key %s) unhurt: %d blows worth %d landed and its health (%d) never fell. Possible cheat, not removed." \
			% [slot, who, key, h["blows"], h["damage"], h["max"]]
	print(line)
	if log_fn.is_valid():
		log_fn.call(line)


# --- movement ----------------------------------------------------------------------------------------------------------

## A client's snapshot at `pos`; false = refused (not drawn, not relayed).
func move_ok(slot: int, pos: Vector3) -> bool:
	if _riding(slot) or clock_ms < float(thrown_until.get(slot, -1.0)):
		hist[slot] = [[clock_ms, pos]]   # a catapult's flight isn't walking either
		return true
	var h: Array = hist.get(slot, [])
	if h.is_empty():
		_push(slot, pos)
		return true
	var last: Vector3 = h[-1][1]
	if pos.distance_to(last) > JUMP_M:
		if clock_ms - float(spawned_at.get(slot, -1e9)) <= SPAWN_GRACE_MS or _destination(slot, pos):
			hist[slot] = []
			_push(slot, pos)
			return true
		_fail(slot, "teleport", "%.1f m in one step" % pos.distance_to(last))
		return false
	var walk := _walk_limit(slot)
	var leap := BURST_MS * 1.2 * _jump_factor(slot)   # the Jumping spell's longer leaps, one after another too
	for w: Array in [[W1_MS, maxf(walk * 1.3, leap)], [W4_MS, maxf(walk * 1.6, leap) if leap > BURST_MS * 1.2 else walk * 1.6]]:
		var old: Variant = _at_or_before(h, clock_ms - float(w[0]))
		if old == null:
			continue
		var dt := maxf((clock_ms - float(old[0])) / 1000.0, 0.05)
		var d := _flat(pos - (old[1] as Vector3))
		var allowed := float(w[1]) * dt + SLACK_M * (2.0 if float(w[0]) > W1_MS else 1.0)
		if d > allowed:
			_fail(slot, "speed", "%.1f m in %.1f s (at most %.1f)" % [d, dt, allowed])
			return false
	_push(slot, pos)
	return true


func _push(slot: int, pos: Vector3) -> void:
	var h: Array = hist.get_or_add(slot, [])
	h.append([clock_ms, pos])
	while h.size() > 2 and clock_ms - float(h[1][0]) > W4_MS + 500.0:
		h.pop_front()
	(visited.get_or_add(slot, {}) as Dictionary)[_cell(pos)] = true


static func _flat(v: Vector3) -> float:
	return Vector2(v.x, v.z).length()


static func _cell(p: Vector3) -> Vector3i:
	return Vector3i(floori(p.x / CELL_M), floori(p.y / CELL_M), floori(p.z / CELL_M))


## The newest entry at or before time `t` (null when the history doesn't reach back that far).
static func _at_or_before(h: Array, t: float) -> Variant:
	var best: Variant = null
	for e: Array in h:
		if float(e[0]) <= t:
			best = e
		else:
			break
	return best


## The fastest the slot's character may walk here: its Speed, athleticism and the map's letter (the code's forward +
## strafe diagonal, the faster mode), x Running's cap while it runs.
func _walk_limit(slot: int) -> float:
	var f: Node = world.figures.get(slot) if world != null else null
	var st: Variant = f.stats if f != null else figure_stats.get(slot)
	return walk_limit(st if st is Dictionary else {}, MoveSpeed.letter())


func _jump_factor(slot: int) -> float:
	var f: Node = world.figures.get(slot) if world != null else null
	var st: Variant = f.stats if f != null else figure_stats.get(slot)
	return Spells.jumping_factor(st) if st is Dictionary else 1.0


static func walk_limit(st: Dictionary, letter: String) -> float:
	# SPRINT moves a holstered player at player.gd SPRINT_FACTOR x the walk (HOLSTER alone 1.25 x); an honest
	# sprinter is never refused or kicked (the factor isn't reported, so it is always allowed)
	var w := maxf(MoveSpeed.max_speed(st, letter), WALK_MS) * SPRINT_FACTOR
	if int(st.get("flags", 0)) & Spells.F_RUNNING:
		w *= Spells.RUNNING_CAP
	return w


func _riding(slot: int) -> bool:
	var ns: Node = world.level.get("net_shared") if world != null and world.level != null else null
	if ns == null or not (ns.get("riders") is Dictionary):
		return false
	return (ns.riders as Dictionary).values().has(slot)


## A place one can arrive at in one step: a level mark (starts, restarts, the teleporters' flats) or a place this
## player stood before (the Teleport spell's marks are such places).
func _destination(slot: int, pos: Vector3) -> bool:
	var c := _cell(pos)
	var v: Dictionary = visited.get(slot, {})
	for dx in [-1, 0, 1]:
		for dy in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				if v.has(c + Vector3i(dx, dy, dz)):
					return true
	var lv: Node = world.level if world != null else null
	if lv == null:
		return false
	for mk: Dictionary in lv.get("markers") if lv.get("markers") != null else []:
		if (mk["pos"] as Vector3).distance_to(pos) <= NEAR_M:
			return true
	var mach: Node = lv.get("machinery")
	if mach != null and mach.get("flats") is Dictionary:
		for id: Variant in mach.flats:
			var fp: Variant = (mach.flats[id] as Dictionary).get("pos")
			if fp is Vector3 and (fp as Vector3).distance_to(pos) <= NEAR_M * 2.0:
				return true
	return false


# --- blows -------------------------------------------------------------------------------------------------------------

## A client's blow on `target` (a host creature or another player's figure) for `n` damage; false = refused.
func blow_ok(slot: int, target: Node, n: int) -> bool:
	var f: Node = world.figures.get(slot)
	if f == null or target == null or not is_instance_valid(target):
		return true   # nothing to check against (the handler ignores it anyway)
	var d: float = (f as Node3D).global_position.distance_to((target as Node3D).global_position)
	var ranged := d > REACH_M + REACH_SLACK_M
	if ranged:
		if not _spend_arrow(slot):
			_fail(slot, "reach", "a blow from %.1f m (reach %.1f m) with no arrow in flight" % [d, REACH_M])
			return false
		if d > ARROW_RANGE_M:
			_fail(slot, "reach", "an arrow's blow from %.1f m" % d)
			return false
		if not _sees(f, target, LOS_RANGED):
			_fail(slot, "sight", "an arrow's blow through a wall (%.1f m)" % d)
			return false
	elif not _sees(f, target):
		_fail(slot, "sight", "a blow through a wall (%.1f m)" % d)
		return false
	var top := max_blow(slot, f.stats, target, ranged)
	if n > top + DAMAGE_SLACK:
		_fail(slot, "damage", "%d damage (at most %d)" % [n, top])
		return false
	return true


## A lunge's knockback (UserKnock 21, MonsterKnock 22): the lunger's figure ran into its target, so within a blow's
## reach (+ slack) and in sight, as a blow.
func knock_ok(slot: int, target: Node) -> bool:
	var f: Node = world.figures.get(slot)
	if f == null or target == null or not is_instance_valid(target):
		return f == null
	var d: float = (f as Node3D).global_position.distance_to((target as Node3D).global_position)
	if d > REACH_M + REACH_SLACK_M:
		_fail(slot, "reach", "a knockback from %.1f m" % d)
		return false
	if not _sees(f, target):
		_fail(slot, "sight", "a knockback through a wall (%.1f m)" % d)
		return false
	return true


func _sees(a: Node, b: Node, heights: Array = LOS_UP) -> bool:
	var space := (a as Node3D).get_world_3d().direct_space_state
	for up: float in heights:
		var q := PhysicsRayQueryParameters3D.create((a as Node3D).global_position + Vector3(0, up, 0),
			(b as Node3D).global_position + Vector3(0, up, 0), 1)
		if space.intersect_ray(q).is_empty():
			return true
	return false


## The most a blow by a player with record `st` can do to `target` (combat.gd's chain at its best rolls). Once the
## slot's character is checked (CHARACTER), the host's own values: its checked skills and Strength plus what play can
## add (race, worn items, the Strength spell), and the best weapon it owns, never what its STATS say.
func max_blow(slot: int, st: Dictionary, target: Node, ranged: bool) -> int:
	var types: Array = _types()
	var wt := int(st.get("weapon_type", -1))
	var w_max := 4 + (int((st.get("skills", {}) as Dictionary).get(Character.HAND_TO_HAND, 0)) / 7)   # bare: H2H/7 + 4
	var skill := 0
	for v: Variant in (st.get("skills", {}) as Dictionary).values():
		skill = maxi(skill, int(v))
	var strength := int((st.get("attributes", {}) as Dictionary).get("str", 100))
	var ck := checked(slot)
	if not ck.is_empty():
		w_max = 4 + skill_top(slot, Character.HAND_TO_HAND) / 7
		skill = skill_top(slot, Character.HAND_TO_HAND)
		strength = attr_top(slot, "str")
		for t: int in owned_types(slot):
			if t >= 0 and t < types.size() and t < Character.WEAPON_SKILL.size():
				skill = maxi(skill, skill_top(slot, int(Character.WEAPON_SKILL[t])))
				if not ranged:
					w_max = maxi(w_max, int(types[t].get("max", 0)))
		wt = -1   # the owned weapons above, not the reported one
	if ranged:
		for t: Dictionary in types:
			w_max = maxi(w_max, int(t.get("max", 0)) * 2)   # the arrow's own roll and the bow's (arrow_projectile.gd damage)
	elif wt >= 0 and wt < types.size():
		w_max = int(types[wt].get("max", w_max))
	var top := Combat.blow_scale(maxi(w_max, Combat.crit_damage(w_max, 4)), mini(maxi(skill, 1), 200), strength, false, 9) + 10
	var ts: Variant = target.get("stats")
	if target.has_method("creature_type"):
		var lv: Node = world.level
		var play := int(lv.play_number()) if lv != null and lv.has_method("play_number") else 1
		if CreatureSpecials.type_rule_applies(play, target):
			top = Combat.BLOW_CLAMP   # the play 5 weapon's kill
		if not ranged and Combat.blunt_on_skeleton(Combat.BLUNT_SKILL, target):
			top = top * 3 / 2   # a blunt weapon's x1.5 on a Skeleton (Combat.blunt_blow)
		var ai: Variant = target.get("ai")
		var f: Node = world.figures.get(slot)
		if ai != null and ai.get("_aware") is Dictionary and f != null and not (ai._aware as Dictionary).has(f.get_instance_id()):
			top = maxi(top, int((ts as Dictionary).get("wounds_max", 0)) if ts is Dictionary else top)   # a backstab
	return mini(top, Combat.BLOW_CLAMP)


static var _wt: Array = []


static func _types() -> Array:
	if _wt.is_empty():
		var c: Variant = Data.read_json(Data.build_dir.path_join("weapons/combat.json"))
		_wt = Combat.weapon_types(c.get("weapon_types", [])) if c is Dictionary else []   # modern ranges
	return _wt


# --- arrows and casts --------------------------------------------------------------------------------------------------

func fire_ok(slot: int) -> bool:
	var f: Node = world.figures.get(slot)
	var wt := int((f.stats as Dictionary).get("weapon_type", -1)) if f != null else -1
	if f != null and not Missile.is_bow(wt):
		_fail(slot, "item", "an arrow with no bow ready (weapon type %d)" % wt)
		return false
	(arrows.get_or_add(slot, []) as Array).append(clock_ms)
	return true


func arrow_hit_ok(slot: int) -> bool:
	var a: Array = arrows.get(slot, [])
	for k in a.size():
		if clock_ms - float(a[k]) <= ARROW_MS:
			return true   # the stick; the blow (U2MAttack) spends the arrow
	_fail(slot, "item", "an arrow hit with no arrow fired")
	return false


func _spend_arrow(slot: int) -> bool:
	var a: Array = arrows.get(slot, [])
	while not a.is_empty() and clock_ms - float(a[0]) > ARROW_MS:
		a.pop_front()
	if a.is_empty():
		return false
	a.pop_front()
	return true


## With a checked character the spell must be one it knows (its book, a scroll it owns, Dispel Sigil on a map with
## sigils) or one of its owned magic items' (those cost nothing), and a book spell costs what the host works out
## (spells.gd cost, at the most the caster's school skill can be) from the host's spell points.
func cast_ok(slot: int, s: Variant) -> bool:
	if not (s is Dictionary):
		return true
	var cost := int((s as Dictionary).get("cost", 0)) if ((s as Dictionary).get("cost") is int or (s as Dictionary).get("cost") is float) else 0
	var ck := checked(slot)
	if not ck.is_empty():
		return _cast_checked(slot, s, cost, ck)
	if cost <= 0 or not known_sp.has(slot):
		return true   # an item's or a scroll's cast costs nothing; no record yet: nothing to check against
	if not _spend_sp(slot, cost, int(known_sp[slot])):
		_fail(slot, "cast", "a %d point spell with %d spell points" % [cost, int(known_sp[slot])])
		return false
	return true


# --- failures ----------------------------------------------------------------------------------------------------------

func _fail(slot: int, kind: String, detail: String) -> void:
	var f: Array = fails.get_or_add(slot, [])
	for e: Array in f:
		if str(e[1]) == kind and clock_ms - float(e[0]) < SAME_KIND_MS:
			return   # refused, but counted once per kind every 2 s (20 snapshots a second are one failure)
	f.append([clock_ms, kind])
	while not f.is_empty() and clock_ms - float(f[0][0]) > KICK_WINDOW_MS:
		f.pop_front()
	fail_log.append([slot, kind, detail])
	var who := str(world.net.players.get(slot, {}).get("name", "")) if world != null and world.net != null else ""
	var key: String = world.net.slot_key(slot) if world != null and world.net != null else ""
	var line := "host check: slot %d (%s, install key %s) %s: %s" % [slot, who, key, kind, detail]
	print(line)
	if log_fn.is_valid():
		log_fn.call(line)
	if f.size() >= KICK_AFTER and world != null and world.net != null:
		kicks.append(slot)
		forget(slot)   # the slot is free for the next player, who starts clean
		world.net.kick(slot, "host checks: " + kind)


# --- characters -----------------------------------------------------------------------------------------------------

const MAX_ITEMS := 120          # carried items, nested included (a pack this full is already far past any real one)
const MAX_QTY := 999


## A client's character as the host sees it at each start: its point tier and every item it carries (nested too). Also
## its base attributes and skills (without timed effects, the race's and worn items' bonuses), its health and spell
## point maxima and its spell book, so the host keeps its own copy of what it may do; an item is [type, material, qty,
## condition, max condition, magic record id (-1), potion kind (-1), item id (-1)].
static func character_summary(stats: Dictionary, inventory: RefCounted, book: Dictionary = {}) -> Dictionary:
	var items := []
	var stack: Array = (inventory.get("items") as Array).duplicate() if inventory != null else []
	while not stack.is_empty() and items.size() <= MAX_ITEMS:
		var it: Variant = stack.pop_front()
		if not (it is Dictionary):
			continue
		items.append(item_entry(it))
		if (it as Dictionary).get("contents") is Array:
			stack.append_array(it["contents"])
	var attrs := {}
	for k: String in Character.ATTRIBUTES:
		attrs[k] = ActiveEffectsHC.base_attribute(stats, k)
	var skills := {}
	for id in Character.SKILLS.size():
		skills[id] = ActiveEffectsHC.base_skill(stats, id)
	var bk := []
	for id: Variant in book:
		bk.append([int(id), int((book[id] as Dictionary).get("delivery", 0)) if book[id] is Dictionary else 0])
	return {"tier": int(stats.get("tier", 0)), "items": items, "attributes": attrs, "skills": skills,
		"wounds_max": int(stats.get("wounds_max", 0)), "sp_max": int(stats.get("spell_points_max", 0)), "book": bk}


static func _int_or(v: Variant, dflt: int) -> int:
	return int(v) if (v is int or v is float) else dflt


static func item_entry(it: Dictionary) -> Array:
	var mg: Variant = it.get("magic")
	return [_int_or(it.get("type"), -1), _int_or(it.get("material"), 0), _int_or(it.get("qty"), 1),
		_int_or(it.get("condition"), 0), _int_or(it.get("max_condition"), 0),
		_int_or((mg as Dictionary).get("id"), -2) if mg is Dictionary else -1, _int_or(it.get("potion"), -1), _int_or(it.get("id"), -1)]


## Why the host refuses a character ("" = fine): over the game's point budget (PvP games: the class list's rule,
## 0x33CA3), keys or goal items at a PvP start, an item no template makes, a material, quantity or condition no item
## of that template can have, or a pack past any real size.
static func character_refusal(summary: Dictionary, settings: Dictionary, strict := false) -> String:
	if strict:
		var why := stats_refusal(summary)
		if why != "":
			return why
	var pvp := NetRulesHC.competitive(int(settings.get("type", NetRulesHC.Type.COOP)), str(settings.get("letter", "N")))
	if pvp and not NetRulesHC.class_refusal(int(summary.get("tier", 0)), int(settings.get("points", NetRulesHC.DEFAULT_POINTS))).is_empty():
		return "over the point budget"
	var list: Variant = summary.get("items", [])
	if not (list is Array) or (list as Array).size() > MAX_ITEMS:
		return "too many items"
	var tpl: Array = ItemsHC.tables().get("templates", [])
	for e: Variant in list:
		if not (e is Array) or (e as Array).size() < 5:
			return "bad item entry"
		var type := int(e[0])
		var mat := int(e[1])
		if type < 0 or type >= tpl.size():
			return "unknown item %d" % type
		if pvp and type in NetRulesHC.CRITICAL_TYPES:
			return "a key or goal item at the start"
		if mat < 0 or mat > 9 or int(e[2]) < 1 or int(e[2]) > MAX_QTY:
			return "item %d out of range" % type
		var top := int((tpl[type] as Dictionary).get("max_condition", 0)) * 10
		if int(e[3]) > int(e[4]) or (top > 0 and int(e[4]) > top):
			return "item %d condition" % type
	return ""


## A character's stats and book past anything the game makes (base attributes and skills cap at 100, advancement.gd
## CAP), a magic item or spell scroll no record makes. Missing stats count as wrong (`strict`: every client of this
## build sends them).
static func stats_refusal(summary: Dictionary) -> String:
	var attrs: Variant = summary.get("attributes")
	var skills: Variant = summary.get("skills")
	if not (attrs is Dictionary) or not (skills is Dictionary):
		return "no stats"
	for k: String in Character.ATTRIBUTES:
		var v := _int_or((attrs as Dictionary).get(k), -1)
		if v < 0 or v > ATTR_CAP:
			return "attribute %s %d" % [k, v]
	for k: Variant in skills:
		var v := _int_or((skills as Dictionary)[k], -1)
		if not (k is int) or int(k) < 0 or int(k) >= Character.SKILLS.size() or v < 0 or v > SKILL_CAP:
			return "skill %s" % str(k).left(8)
	var wm := _int_or(summary.get("wounds_max"), -1)
	if wm < 1 or wm > WOUNDS_CAP:
		return "health %d" % wm
	var sp := _int_or(summary.get("sp_max"), -1)
	if sp < 0 or sp > _int_or((attrs as Dictionary).get("int"), 0) * SP_PER_INT + 4:
		return "spell points %d" % sp
	var bk: Variant = summary.get("book", [])
	if not (bk is Array) or (bk as Array).size() > 64:
		return "spell book"
	for e: Variant in bk:
		if not (e is Array) or (e as Array).size() < 2 or Spells.template(_int_or(e[0], 0)).is_empty() \
				or _int_or(e[1], -1) < 0 or _int_or(e[1], -1) >= Spells.DELIVERY_PERCENT.size():
			return "spell book entry"
	for e: Variant in summary.get("items", []):
		if not (e is Array) or (e as Array).size() < 8:
			return "bad item entry"
		var mid := _int_or(e[5], -1)
		if mid != -1 and MagicItemsHC.record(mid).is_empty():
			return "magic item %d" % mid
		if _int_or(e[0], -1) == SCROLL_TYPE and _int_or(e[7], -1) >= SCROLL_BASE \
				and Spells.template(_int_or(e[7], -1) - SCROLL_BASE).is_empty():
			return "spell scroll %d" % _int_or(e[7], -1)
	return ""


## The character refused: logged and the player removed at once (one bad character is not a lag spike).
func refuse_character(slot: int, why: String) -> void:
	fail_log.append([slot, "character", why])
	var who := str(world.net.players.get(slot, {}).get("name", "")) if world != null and world.net != null else ""
	var line := "host check: slot %d (%s) character: %s" % [slot, who, why]
	print(line)
	if log_fn.is_valid():
		log_fn.call(line)
	kicks.append(slot)
	forget(slot)
	if world != null and world.net != null:
		world.net.kick(slot, "character")


const NetRulesHC := preload("res://scripts/net_rules.gd")
const ItemsHC := preload("res://scripts/items.gd")


## A slot's player went (kicked, left): its history goes.
func forget(slot: int) -> void:
	for d: Dictionary in [hist, visited, spawned_at, known_sp, held_sp, arrows, fails, died_at, health, _unhurt_at]:
		d.erase(slot)


# --- the checked character ------------------------------------------------------------------------------------------
## The host's own copy of each client's character: the summary it checked (net_session.gd checked_chars, kept across
## levels until the next CHARACTER), plus what it handed that player since (pick-ups, by uid). The host uses these, not
## the client's STATS, for what a blow, an arrow or a spell can be; STATS may only move what play moves (health,
## spell points, the Shield, the armour, the ready weapon among those it owns, the timed bonuses within their reach).
const ActiveEffectsHC := preload("res://scripts/active_effects.gd")
const MagicItemsHC := preload("res://scripts/magic_items.gd")
const ATTR_CAP := 100              # advancement.gd CAP: no base attribute goes past it
const SKILL_CAP := 100             # ... nor a base skill
const RACE_SKILL_MAX := 15         # character_maker.gd RACE_BONUS: the most a race adds to a skill
const RUN_JUMP_MAX := 100          # the Jumping and Running spells' skills (1, 7): generous
const WOUNDS_CAP := 2000
const SP_PER_INT := 4              # spell points <= Int x sp_mult / 256; the largest sp_mult is 768 (slack to 1024)
const SHIELD_CAP := 5000
const ARMOUR_CAP := 40
const PVP_MIN_WOUNDS := 64         # player.gd PVP_MIN_WOUNDS (PVP MAGIC raises the frailest to it after the start)
const SCROLL_TYPE := 21            # spell_caster.gd SCROLL_TYPE: item id >= 10000 is a spell scroll of id - 10000
const SCROLL_BASE := 10000
var test_checked := {}             # slot -> checked character when there is no session (tests)


func checked(slot: int) -> Dictionary:
	var n: Node = world.net if world != null else null
	if n != null and n.get("checked_chars") is Dictionary:
		return (n.checked_chars as Dictionary).get(slot, {})
	return test_checked.get(slot, {})


## A checked CHARACTER: kept, and the slot's figure takes its stats.
func accept_character(slot: int, summary: Dictionary) -> void:
	var c := summary.duplicate(true)
	c["granted"] = {}
	var book := {}
	for e: Array in c.get("book", []):
		book[int(e[0])] = int(e[1])
	c["book_ids"] = book
	var n: Node = world.net if world != null else null
	if n != null and n.get("checked_chars") is Dictionary:
		n.checked_chars[slot] = c
	else:
		test_checked[slot] = c
	if known_sp.has(slot):
		known_sp[slot] = clampi(int(known_sp[slot]), 0, int(c["sp_max"]))
	var f: Node = world.figures.get(slot) if world != null else null
	if f != null and f.get("stats") is Dictionary:
		var st: Dictionary = f.stats
		st["attributes"] = (c["attributes"] as Dictionary).duplicate()
		st["skills"] = (c["skills"] as Dictionary).duplicate()
		st["wounds_max"] = int(c["wounds_max"])


func _play() -> int:
	var lv: Node = world.level if world != null else null
	return maxi(int(lv.play_number()) if lv != null and lv.has_method("play_number") else 1, 1)


## The most an attribute can be in play: its checked base plus the Strength / Haste spells at this play (1 + 10 a
## level, spells.json) and slack.
func attr_top(slot: int, key: String) -> int:
	var ck := checked(slot)
	return _int_or((ck.get("attributes", {}) as Dictionary).get(key), ATTR_CAP) + 1 + 10 * _play() + 10


## The most a skill can be in play: its checked base plus the race's bonus and every owned magic item's (APP).
func skill_top(slot: int, id: int) -> int:
	var ck := checked(slot)
	var app := 0
	for mid: int in owned_magic(slot):
		for v: Variant in (MagicItemsHC.record(mid).get("app", {}) as Dictionary).values():
			app += maxi(int(v), 0)
	var top := _int_or((ck.get("skills", {}) as Dictionary).get(id), SKILL_CAP) + RACE_SKILL_MAX + app
	return top + (RUN_JUMP_MAX if id in [1, 7] else 0)


## Every item the slot owns as the host knows it: its checked entries and what the host handed it since.
func owned_entries(slot: int) -> Array:
	var ck := checked(slot)
	var out: Array = (ck.get("items", []) as Array).duplicate()
	for it: Variant in (ck.get("granted", {}) as Dictionary).values():
		var stack: Array = [it]
		while not stack.is_empty():
			var x: Variant = stack.pop_front()
			if x is Dictionary:
				out.append(item_entry(x))
				if (x as Dictionary).get("contents") is Array:
					stack.append_array(x["contents"])
	return out


func owned_types(slot: int) -> Array:
	var out := []
	for e: Array in owned_entries(slot):
		if not out.has(int(e[0])):
			out.append(int(e[0]))
	return out


func owned_magic(slot: int) -> Array:
	var out := []
	for e: Array in owned_entries(slot):
		if int(e[5]) >= 0 and not out.has(int(e[5])):
			out.append(int(e[5]))
	return out


## A client's STATS record, held to what play can change: attributes and skills within their tops, health and spell
## points within the checked maxima, the ready weapon only one it owns, the Shield and the armour within any real
## value. No checked character yet: as it came (the gate keeps those out on a checked host).
func clean_record(slot: int, rec: Dictionary) -> Dictionary:
	var ck := checked(slot)
	if ck.is_empty():
		return rec
	var r := rec.duplicate(true)
	var attrs := {}
	var ra: Dictionary = rec.get("attributes") if rec.get("attributes") is Dictionary else {}
	for k: String in Character.ATTRIBUTES:
		var base := _int_or((ck["attributes"] as Dictionary).get(k), 0)
		attrs[k] = clampi(_int_or(ra.get(k), base), 0, attr_top(slot, k))
	r["attributes"] = attrs
	var skills := {}
	var rs: Dictionary = rec.get("skills") if rec.get("skills") is Dictionary else {}
	for id in Character.SKILLS.size():
		var base := _int_or((ck["skills"] as Dictionary).get(id), 0)
		skills[id] = clampi(_int_or(rs.get(id), base), -1000, skill_top(slot, id))
	r["skills"] = skills
	var wmax := maxi(int(ck["wounds_max"]), PVP_MIN_WOUNDS)
	r["wounds_max"] = clampi(_int_or(rec.get("wounds_max"), int(ck["wounds_max"])), 1, wmax)
	r["wounds"] = clampi(_int_or(rec.get("wounds"), int(r["wounds_max"])), -1000000, int(r["wounds_max"]))
	var wt := _int_or(rec.get("weapon_type"), -1)
	r["weapon_type"] = wt if wt >= 0 and owned_types(slot).has(wt) else -1
	r["shield"] = clampi(_int_or(rec.get("shield"), 0), 0, SHIELD_CAP)
	if rec.get("armour") is Array:
		r["armour"] = (rec["armour"] as Array).map(func(v: Variant) -> int: return clampi(_int_or(v, 0), 0, ARMOUR_CAP))
	r["sp"] = clampi(_int_or(rec.get("sp"), 0), 0, int(ck["sp_max"]))
	r["held"] = clampi(_int_or(rec.get("held"), 0), 0, maxi(int(ck["sp_max"]) - int(r["sp"]), 0))
	return r


# --- spells ---------------------------------------------------------------------------------------------------------
const TOUCH_M := 1.92              # spell_caster.gd TOUCH_RANGE (192 units, modern; original mode has no limit)
const ORIGIN_M := 4.0              # a missile or an arrow leaves this close to its caster's figure (latency, a sprint)
const REFLECT_MS := 10000.0        # a reflection sends back a missile cast this recently
const REFLECT_RANGE_M := 80.0
var casts: Array = []              # [clock_ms, slot, spell id] of the missiles cast lately


func _cast_checked(slot: int, s: Dictionary, cost: int, ck: Dictionary) -> bool:
	var id := _int_or(s.get("id"), 0)
	var t := Spells.template(id)
	if t.is_empty():
		_fail(slot, "cast", "no spell %d" % id)
		return false
	var book: Dictionary = ck.get("book_ids", {})
	var from_item := item_spells(slot).has(id)
	var known := book.has(id) or scroll_spells(slot).has(id) or (id == Spells.DISPEL_SIGIL and _sigils_here())
	if not known and not from_item:
		_fail(slot, "cast", "a spell it doesn't know (%d)" % id)
		return false
	if from_item and cost <= 0:
		return true   # a magic item's use costs nothing (spell_caster.gd use_magic_item)
	var tt := t.duplicate()
	tt["delivery"] = clampi(int(book.get(id, int(t.get("delivery", 0)))), 0, Spells.DELIVERY_PERCENT.size() - 1)
	var need := Spells.cost(tt, clampi(skill_top(slot, Spells.school_skill(t)), 0, 110))
	var have := int(known_sp.get(slot, int(ck.get("sp_max", 0))))
	if not _spend_sp(slot, need, have):
		_fail(slot, "cast", "a %d point spell with %d spell points" % [need, have])
		return false
	return true


## The spells the slot's owned magic items cast (every spell of their records; the Chameleon / Shadow items' too).
func item_spells(slot: int) -> Array:
	var out := []
	var stealth: Dictionary = preload("res://scripts/spell_caster.gd").ITEM_STEALTH_SPELLS
	for mid: int in owned_magic(slot):
		for v: Variant in MagicItemsHC.record(mid).get("spells", []):
			if int(v) > 0 and not out.has(int(v)):
				out.append(int(v))
		if stealth.has(mid):
			out.append(int(stealth[mid]))
	return out


## The spells of the spell scrolls the slot owns (learnt from them in play).
func scroll_spells(slot: int) -> Array:
	var out := []
	for e: Array in owned_entries(slot):
		if int(e[0]) == SCROLL_TYPE and int(e[7]) >= SCROLL_BASE:
			out.append(int(e[7]) - SCROLL_BASE)
	return out


func _sigils_here() -> bool:
	var sg: Node = world.level.get("sigils") if world != null and world.level != null else null
	return sg != null and not (sg.get("sigils") as Dictionary).is_empty()


## A missile seen cast (a client's accepted UserSpell, the host's own, a bot's): a reflection may send it back.
func cast_seen(slot: int, s: Variant) -> void:
	if not (s is Dictionary):
		return
	casts.append([clock_ms, slot, _int_or((s as Dictionary).get("id"), 0)])
	while not casts.is_empty() and clock_ms - float(casts[0][0]) > REFLECT_MS:
		casts.pop_front()


## A missile or an arrow leaves from near its sender's figure (not next to its target).
func origin_ok(slot: int, at: Variant) -> bool:
	var f: Node = world.figures.get(slot) if world != null else null
	if f == null:
		return true
	if not (at is Vector3) or not (at as Vector3).is_finite():
		_fail(slot, "origin", "no place")
		return false
	var d := (at as Vector3).distance_to((f as Node3D).global_position)
	if d > ORIGIN_M:
		_fail(slot, "origin", "a missile from %.1f m away from it" % d)
		return false
	return true


## A touch spell (InternalSpell): its target within touch reach of the caster's figure (modern; the original's pick
## has no distance, kept in original mode) and in its sight.
func touch_ok(slot: int, target: Node) -> bool:
	var f: Node = world.figures.get(slot) if world != null else null
	if f == null or target == null or not is_instance_valid(target):
		return f == null
	var d: float = (f as Node3D).global_position.distance_to((target as Node3D).global_position)
	if d > TOUCH_M + REACH_SLACK_M and not Spells.original_effects():
		_fail(slot, "reach", "a touch spell from %.1f m" % d)
		return false
	if not _sees(f, target, LOS_RANGED):
		_fail(slot, "sight", "a touch spell through a wall (%.1f m)" % d)
		return false
	return true


## A reflected missile landing on another machine's target (spell_projectile.gd _reflect): only a spell someone else
## cast lately, on a target the reflector sees within a missile's range. No cost (the caster paid).
func reflect_ok(slot: int, s: Dictionary, target: Node) -> bool:
	var id := _int_or(s.get("id"), 0)
	var seen := false
	for c: Array in casts:
		seen = seen or (int(c[1]) != slot and int(c[2]) == id and clock_ms - float(c[0]) <= REFLECT_MS)
	if not seen:
		_fail(slot, "cast", "a reflection of a spell nobody cast (%d)" % id)
		return false
	var f: Node = world.figures.get(slot) if world != null else null
	if f == null or target == null or not is_instance_valid(target):
		return f == null
	var d: float = (f as Node3D).global_position.distance_to((target as Node3D).global_position)
	if d > REFLECT_RANGE_M or not _sees(f, target, LOS_RANGED):
		_fail(slot, "reach", "a reflection from %.1f m or out of sight" % d)
		return false
	return true


# --- respawns -------------------------------------------------------------------------------------------------------
## The death room opens NetRules.DEATH_ROOM_MS (2 s) after a death; a respawn comes from it. The host takes one only
## from a player it saw die at least RESPAWN_MIN_MS ago (latency may bunch the two messages).
const RESPAWN_MIN_MS := 1000.0
var died_at := {}                  # slot -> clock_ms of its last death (UserDeath)


func died(slot: int) -> void:
	died_at[slot] = clock_ms
	health.erase(slot)
	loot_left[slot] = LOOT_ITEMS


func respawn_due(slot: int) -> bool:
	return died_at.has(slot) and clock_ms - float(died_at[slot]) >= RESPAWN_MIN_MS


# --- items ----------------------------------------------------------------------------------------------------------
const LOOT_ITEMS := 2              # net_flow.gd drop_class_loot: a healing draught and one more thing
const LOOT_MS := 5000.0
const LOOT_QTY := 16               # arrows: 8-16
var loot_left := {}                # slot -> class loot items its death may still put down


## The host handed `it` to the slot (a granted pick-up): it owns it now.
func grant(slot: int, it: Dictionary) -> void:
	var ck := checked(slot)
	if ck.is_empty():
		return
	(ck["granted"] as Dictionary)[_int_or(it.get("uid"), -1)] = it.duplicate(true)


## A client puts `it` from its pack into the world: the host's copy of it when the slot owns such an item (by the uid
## the host handed it, else an unused checked entry of the same kind, material, magic, potion and id), held to what
## that item can be (quantity, condition, the magic record's own values); {} when it doesn't own one. What it puts
## down is no longer its.
func take_owned(slot: int, it: Dictionary, depth := 0) -> Dictionary:
	var ck := checked(slot)
	if ck.is_empty() or depth > 4:
		return {}
	var uid := _int_or(it.get("uid"), -1)
	var g: Dictionary = ck["granted"]
	if g.has(uid):
		var mine: Dictionary = (g[uid] as Dictionary).duplicate(true)
		g.erase(uid)
		mine["qty"] = clampi(_int_or(it.get("qty"), 1), 1, maxi(_int_or(mine.get("qty"), 1), 1))
		return mine
	var e := item_entry(it)
	for o: Array in ck["items"]:
		if int(o[0]) != int(e[0]) or int(o[1]) != int(e[1]) or int(o[5]) != int(e[5]) or int(o[6]) != int(e[6]) \
				or int(o[7]) != int(e[7]) or int(o[2]) < 1:
			continue
		var q := clampi(int(e[2]), 1, int(o[2]))
		o[2] = int(o[2]) - q
		var out := it.duplicate(true)
		out["qty"] = q
		out["max_condition"] = int(o[4])
		out["condition"] = clampi(int(e[3]), 0, int(o[4]))
		if int(e[5]) >= 0:
			var charges := _int_or((it["magic"] as Dictionary).get("charges"), 0)
			MagicItemsHC.attach(out, int(e[5]))   # the record's own values, not the client's
			if out.get("magic") is Dictionary:
				out["magic"]["charges"] = clampi(charges, 0, int(out["magic"].get("max", 0)))
		else:
			out.erase("magic")
		if it.get("contents") is Array:
			var inner := []
			for x: Variant in it["contents"]:
				if x is Dictionary:
					var y := take_owned(slot, x, depth + 1)
					if not y.is_empty():
						inner.append(y)
			out["contents"] = inner
		return out
	if int(e[0]) in NetRulesHC.CRITICAL_TYPES and world != null and world.get("keys_of") is Dictionary:
		for k: Variant in (world.keys_of as Dictionary).get(slot, []):
			if k is Dictionary and _int_or((k as Dictionary).get("uid"), -2) == uid and _int_or(k.get("type"), -2) == int(e[0]):
				return (it as Dictionary).duplicate(true)   # co-op: a key its record listed (a found or given one)
	return {}


## A PvP death's class loot (net_flow.gd drop_class_loot, new items its machine makes): at most two plain items
## (no magic, nothing inside, no key or goal item, a small stack), within a few seconds of a death the host saw.
func loot_ok(slot: int, it: Dictionary) -> Dictionary:
	if not died_at.has(slot) or clock_ms - float(died_at[slot]) > LOOT_MS or int(loot_left.get(slot, LOOT_ITEMS)) <= 0:
		return {}
	var nf: Node = world.level.get("net_flow") if world != null and world.level != null else null
	if nf == null or not nf.competitive():
		return {}
	var e := item_entry(it)
	var tpl: Array = ItemsHC.tables().get("templates", [])
	if it.has("magic") or it.has("contents") or int(e[0]) < 0 or int(e[0]) >= tpl.size() or int(e[0]) in NetRulesHC.CRITICAL_TYPES \
			or int(e[2]) < 1 or int(e[2]) > LOOT_QTY or int(e[1]) < 0 or int(e[1]) > 9:
		return {}
	loot_left[slot] = int(loot_left.get(slot, LOOT_ITEMS)) - 1
	var out := (it as Dictionary).duplicate(true)
	out.erase("id")
	return out
