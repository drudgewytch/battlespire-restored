extends RefCounted
## One bot's mind. Every physics frame it writes its body's intents (the player's own: move, yaw_delta, pitch_delta,
## swing, use, jump); at the skill's decision rate it looks around (bot_sense.gd), remembers, and picks the goal with
## the best desire / (1 + distance / 20 m):
## - health (a heal potion, Cure Health) when hurt, a better weapon or armour, arrows for a bow, any item when idle
## - an enemy it sees or remembers (retreat when badly hurt and the enemy isn't)
## - capture the flag by role (bot_manager.gd ctf_goal)
## - a wander point.
## Combat as a person plays: face the enemy at a limited turn rate, swing with a drag in a chosen sector inside the
## weapon's reach and arc, strafe and back off between swings, lead missiles (bows, spells) by the target's speed with
## an aim error, heal and buff itself.

const BotBody := preload("res://scripts/bot_body.gd")
const Water := preload("res://scripts/water.gd")
const BotSense := preload("res://scripts/bot_sense.gd")
const BotNav := preload("res://scripts/bot_nav.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const Spells := preload("res://scripts/spells.gd")
const Combat := preload("res://scripts/combat.gd")
const Items := preload("res://scripts/items.gd")
const Projectile := preload("res://scripts/spell_projectile.gd")
const ArrowProjectile := preload("res://scripts/arrow_projectile.gd")
const PC := preload("res://scripts/player_constants.gd")
const BotSpells := preload("res://scripts/bot_spells.gd")
const BotDodge := preload("res://scripts/bot_dodge.gd")
const BotRide := preload("res://scripts/bot_ride.gd")
const LINK_SKIP_MS := 30000.0             # a lift, teleport or switch that failed this bot: not tried again this long
const DODGE_MS := 750.0                   # a side step's length (about 1.8 m at the side walk)
const RUN_REACH := 2.5                    # m: an attacker running for the flag fights what blocks it this close (CTF)
const RUN_FIGHT_MS := 3000.0              # then breaks off for RUN_ON_MS and runs on (two attackers met in a corridor)
const RUN_ON_MS := 5000.0

const CURE_HEALTH := 21
const BUFFS := [26, 19, 29, 27, 15]   # Shield, Fire Shield, Haste, Resistance, Spell Reflection
const SHIELD_SPELL := 26
## The stealth spells, used as a person would (Invisibility ends when its bearer attacks; Chameleon and Shadow hide a
## still or sneaking bearer): to get away when hurt and retreating, to close in on an enemy who hasn't seen it yet, and
## on a CTF run for the enemy flag
const STEALTH := [Spells.INVISIBILITY, Spells.CHAMELEON, Spells.SHADOW]
const STEALTH_MS := 15000.0               # not again this soon after one
const AMBUSH_M := Vector2(6.0, 30.0)      # the distances an unseen approach is worth a spell
const REACH_M := 0.9                      # player_combat.gd REACH (90 units)
const ARC_RAD := 200.0 * TAU / 2048.0     # player_combat.gd ARC
const PICK_M := 1.1
const BOW_TYPES := [8, 9, 10]
const BOW_FAR_M := 9.0                     # an enemy this far or more: the bow in the switch slot comes up
const BOW_NEAR_M := 3.5                    # this near with the bow up: the blade comes back
const BOW_WORTH := 0.6                     # a bow worth using: its value at least this share of the blade's
const ARROWS_LOW := 10                     # fewer arrows worn than this: restocking matters more
const SWITCH_GAP_MS := 3000.0
const BLOW_LOS_H := 0.6                    # player_combat.gd LOS_HEIGHT: the blow's line, feet + 0.6 m
const SP_POTION := 40                     # spell_caster.gd POTION_SPELL_POINTS
const SHOT_SETTLE_MS := 300.0             # after a missile ends, the wound it made is seen by then
const LAUNCH_H := 0.5                     # spell_caster.gd LAUNCH_HEIGHT (50 units)

var mgr: Node
var body: Node
var slot := -1
var skill: Dictionary = {}
var rng := RandomNumberGenerator.new()
var pilot := BotBody.Pilot.new()
var role := "fight"                       # deathmatch "fight"; CTF "attack" | "defend" | "escort"
var target: Node = null
var target_since := 0.0
var memory := {}                          # instance id -> {node, pos, vel, seen}
var goal := {}                            # {kind, pos, holder?}
var now := 0.0                            # ms of play
var heard_from := Vector3.INF
var heard_at := -INF
var hurt_by: Node = null
var hurt_at := -INF
var engaged_ms := 0.0
var run_on_until := 0.0                   # CTF: an attacker that fought RUN_FIGHT_MS breaks off until then (ms of play)
var _decide_left := 0.0
var _strafe := 1.0
var _strafe_left := 0.0
var _aim_err := Vector2.ZERO
var _aim_left := 0.0
var _cast_left := 0.0
var _buff_used := {}
var _stealth_at := -INF
var stealth_casts := {}                   # tests, the harness: why ("escape", "ambush", "run") -> casts
var _route_left := 0.0
var _use_left := 0.0
var _drink_left := 0.0
## A bot under half health cast Cure Health again the moment the last cast's animation ended, out-healing a person's
## blows while its points lasted. Now one heal, then HEAL_GAP_MS. ("almost impossible to kill some of the bots"; a
## bots-only match had one heal back 539 of 644 points taken): 10 s between heals, not 4. A bot's Shield (BUFFS) also
## waits SHIELD_GAP_MS after its last cast: it was cast again the moment the last soak was used up, up to 90 points
## each time.
const HEAL_GAP_MS := 10000.0
const SHIELD_GAP_MS := 15000.0
var heal_left := 0.0
var shield_left := 0.0
## A person opens the inventory to take an item; a bot took it the moment it reached it. It stands at the item
## PICK_PAUSE_MS first.
const PICK_PAUSE_MS := 1000.0
var _pick_ms := 0.0
var hold := false                         # tests: stand still (aim only)
var shots := 0                            # missiles released (tests, the report)
var _unreachable := {}                    # holder id -> until when it is left alone (ms)
var _switch_at := -INF
var _switch_type := -2
var weapon_switches := 0                  # the harness: weapon changes seen in fights
var blind_swings := 0                     # the harness: swings held back for a wall between (the blow can't land)
var goal_ms := {}                         # the harness: goal kind -> ms of play spent on it (alive)
var item_drops := {}                      # the harness: why an item errand was dropped ("no way", "stuck") -> count
## What this bot saw its own spells do, per enemy (instance id -> BotSpells seen) and the missiles in flight
var spell_seen := {}
var _shots: Array = []                    # [{proj, key, element, expected, dealt, near, ended}]
var _last_proj: Variant = null
var _dodge := {}                          # {dir, from, until} (ms of play)
var _dodge_rolled := {}                   # missile instance id -> dodged or not (rolled once)
var dodges := 0                           # side steps begun (tests, the report)
## The machinery in use on the way (bot_ride.gd), and the links that failed it lately (index -> until)
var ride: RefCounted = null
var _link_skip := {}
var rides := {}                           # tests, the report: link kind -> uses finished
var trace: Array = []                     # tests: the last links begun and how they ended
## The personality (bot_personality.gd PROFILES); the balanced default until the manager sets one
var persona := {"name": "balanced", "aggression": 1.0, "range_m": 9.0, "retreat_h": 0.25, "item_k": 1.0, "flag_k": 1.0}
## The stuck watch (tests, the harness): a bot that walks a route but stays within STUCK_R of one spot for STUCK_MS
var stuck_events := 0
var stuck_log: Array = []                 # the last few: {t, at, goal, next}
var _sw_at := Vector3.INF
var _sw_ms := 0.0
var _sw_counted := false
const STUCK_MS := 3000.0
const GIVE_UP_REPLANS := 2               # stuck replans on one errand (a link, a switch, an item, a guard spot) before it is dropped
var note_counts := {}                    # tests, the harness: "start ..." note -> how often
var guard_spot := Vector3.INF            # CTF defender: the spot it walks to by its flag (kept until reached)
var guard_picks := 0
var _way := -2                           # the way it is on (bot_links.plan's prefer): -1 walking, a link's i
var _stuck_replans := 0
const STUCK_R := 0.75
## Item 67, the stall watch (the harness): alive and not fighting, yet within STALL_R of one spot for STALL_MS,
## whatever it is doing (riding or waiting at a lift too: "stuck under a lift" is a ride that never ends)
var stall_events := 0
var _st_at := Vector3.INF
var _st_ms := 0.0
const STALL_MS := 10000.0
const STALL_R := 1.0


func _init(manager: Node, b: Node, s: int, sk: Dictionary, seed_value: int) -> void:
	mgr = manager
	body = b
	slot = s
	skill = sk
	rng.seed = seed_value
	pilot.turn_rate = deg_to_rad(float(sk["turn_deg"]))


func health() -> float:
	var st: Dictionary = body.stats
	return float(st.get("wounds", 1)) / maxf(float(st.get("wounds_max", 1)), 1.0)


func respawned() -> void:
	ride = null
	role = mgr.role_for(slot)
	target = null
	memory.clear()
	goal = {}
	guard_spot = Vector3.INF
	_way = -2
	_stuck_replans = 0
	_buff_used.clear()
	heal_left = 0.0
	shield_left = 0.0
	_pick_ms = 0.0
	if mgr != null and mgr.has_method("release_claims"):
		mgr.release_claims(slot)
	pilot.set_route(PackedVector3Array(), Vector3.INF)


## A blow or spell landed from `by` (the direction is known: a person turns to look).
func hurt(by: Node) -> void:
	if by != null and is_instance_valid(by):
		hurt_by = by
		hurt_at = now
		heard_from = (by as Node3D).global_position


## A CaptureFlag answer for this bot (bot_manager.gd inbox): a denial ends the try.
func flag_answer(_msg: Array) -> void:
	goal = {}


func tick(delta: float) -> void:
	now += delta * 1000.0
	if bool(body.dead):
		body.intents = {}
		return
	_drop_shielded()
	var gk := str(goal.get("kind", "none"))
	goal_ms[gk] = float(goal_ms.get(gk, 0.0)) + delta * 1000.0
	_decide_left -= delta * 1000.0
	if _decide_left <= 0.0 and mgr != null and mgr.get("defer_decisions") == true and mgr.has_method("queue_decision"):
		# The decision runs in the next drawn frame (bot_manager.gd _process), spread one or two a frame, not inside
		# the physics frame that steps every body
		_decide_left = 1000.0 / float(skill["decide_hz"])
		mgr.queue_decision(self)
	elif _decide_left <= 0.0 and (mgr == null or not mgr.has_method("take_decision") or mgr.take_decision()):
		# At most DECISIONS_PER_FRAME bots decide in one physics frame; one over waits a frame (they all came due
		# together when the match-start shields dropped)
		_decide_left = 1000.0 / float(skill["decide_hz"])
		perceive()
		decide()
	body.intents = act(delta)
	body.bot_full_rate = ride != null   # player.gd _bot_walk: a lift, leap or drop moves every frame
	body.intents["sprint"] = sprint_wanted(body.intents)
	_leave_spawn_shield(delta)
	_track_shots()
	if dodging() and (ride == null or str(ride.phase) in ["approach", "wait"]):   # never off a moving platform
		body.intents["move"] = BotDodge.move_for(_dodge["dir"], float(body.yaw))
	elif hold:
		body.intents["move"] = Vector2.ZERO


## A target that gains a respawn shield is gone from sight at once (not at the next decision): no chase, swing or cast
## at it; the next decision picks another enemy, or the goal it had. A queued decision (bot_manager.gd _process): what
## tick's would have done, unless the bot died meanwhile.
func run_decision() -> void:
	if bool(body.dead) or not is_instance_valid(body):
		return
	perceive()
	decide()


func _drop_shielded() -> void:
	if target == null or not BotSense.shielded(target):
		return
	memory.erase(BotSense.key(target))
	target = null
	target_since = now
	if goal.get("kind", "") == "enemy":
		goal = {}


# --- looking around -----------------------------------------------------------------------------------------------

func perceive() -> void:
	var dt := 1000.0 / float(skill["decide_hz"])
	for e: Node in mgr.enemies_of(slot):
		var k := BotSense.key(e)
		var recent_hurt: bool = hurt_by == e and now - hurt_at < 1500.0
		var st: Variant = e.get("stats")
		var sneaking: bool = st is Dictionary and bool((st as Dictionary).get("sneak", false))
		var near: bool = (e as Node3D).global_position.distance_to(body.global_position) < float(skill["hear_m"]) and not sneaking
		if BotSense.can_see(body, e, not (recent_hurt or near), int(now)):
			var pos: Vector3 = (e as Node3D).global_position
			var vel := Vector3.ZERO
			if memory.has(k) and now - float(memory[k]["seen"]) < dt * 2.5:
				vel = (pos - memory[k]["pos"]) / maxf((now - float(memory[k]["seen"])) / 1000.0, 0.001)
			if not memory.has(k):
				memory[k] = {"first": now}
			memory[k].merge({"node": e, "pos": pos, "vel": vel, "seen": now}, true)
	for k: int in memory.keys():
		var m: Dictionary = memory[k]
		if not BotSense.alive(m["node"]) or BotSense.shielded(m["node"]) or now - float(m["seen"]) > float(skill["memory_ms"]):
			memory.erase(k)
	# the enemy to fight: seen now (or just lost), nearest, the weaker first when close
	var best: Node = null
	var best_s := INF
	for k: int in memory:
		var m: Dictionary = memory[k]
		var d: float = (m["pos"] as Vector3).distance_to(body.global_position)
		var st: Variant = m["node"].get("stats")
		var eh := float(st.get("wounds", 1)) / maxf(float(st.get("wounds_max", 1)), 1.0) if st is Dictionary else 1.0
		var s := d * (0.6 + 0.4 * eh) + (now - float(m["seen"])) / 300.0
		if m["node"] == target:
			s *= 0.7   # keep the current fight
		if s < best_s:
			best_s = s
			best = m["node"]
	if best != target:
		target = best
		target_since = now
	look_for_missiles()


## A missile it sees coming: a side step after its reaction time, by the skill's chance (rolled per missile).
func look_for_missiles() -> void:
	if dodging() or not _dodge.is_empty() and now < float(_dodge["from"]):
		return
	var th := BotDodge.threat(body, BotDodge.missiles(body.get_tree()))
	if th.is_empty():
		return
	var k: int = (th["node"] as Object).get_instance_id() if is_instance_valid(th["node"]) else 0
	if not _dodge_rolled.has(k):
		if _dodge_rolled.size() > 64:
			_dodge_rolled.clear()
		_dodge_rolled[k] = rng.randf() < float(skill.get("dodge", 0.3))
	if bool(_dodge_rolled[k]):
		var from := now + float(skill["reaction_ms"])
		_dodge = {"dir": th["dir"], "from": from, "until": from + DODGE_MS}
		dodges += 1


func dodging() -> bool:
	return not _dodge.is_empty() and now >= float(_dodge["from"]) and now < float(_dodge["until"])


func sees_target() -> bool:
	if target == null or not memory.has(BotSense.key(target)):
		return false
	return now - float(memory[BotSense.key(target)]["seen"]) < 1000.0 / float(skill["decide_hz"]) * 1.5


func reacted() -> bool:
	return target != null and now - target_since >= float(skill["reaction_ms"])


# --- goals --------------------------------------------------------------------------------------------------------

func decide() -> void:
	if pilot.nav == null and mgr != null and mgr.get("nav") != null:
		pilot.nav = mgr.nav   # corners cut only along a walk the body makes (bot_body.gd Pilot)
	var h := health()
	if ride != null and str(ride.phase) != "approach":
		self_care(h)   # waiting for, riding or pressing something: the goal stands until that is done
		return
	var cands := []   # [score, goal]
	var here: Vector3 = body.global_position
	var cg: Dictionary = mgr.ctf_goal(self)
	# Since players drop loot a sack lies wherever someone died; an attacker on its flag run (or home with the flag)
	# turns aside for one only when hurt, or it stalls by the sack mid-run (and fights there past the run-past limit,
	# which holds only on the flag goal)
	var committed: bool = role == "attack" and str(cg.get("kind", "")) in ["flag", "capture"] and not cg.has("chase") and h >= 0.5 \
		and float(persona.get("flag_k", 1.0)) > 0.0
	for it: Dictionary in mgr.item_spots():
		if committed:
			break
		var holder_by: int = mgr.claimed_by(int(it["id"])) if mgr.has_method("claimed_by") else -1
		if holder_by >= 0 and holder_by != slot:
			continue   # another bot is on its way to it (they all ran for the same item and crowded)
		var want := item_desire(it["items"], h)
		if want > 0.0:
			var d: float = here.distance_to(it["pos"]) * 1.3
			cands.append([want * float(persona["item_k"]) / (1.0 + d / 20.0), {"kind": "item", "pos": it["pos"], "holder": it["id"]}])
	# CTF: an attacker on its way to the enemy flag (or home with it) weighs a fight at half: it runs on, fighting
	# only what blocks it (update's reach), or two attackers stall each other in the middle for the whole match
	var fight_k := 0.5 if role == "attack" and str(cg.get("kind", "")) in ["flag", "capture"] and not cg.has("chase") else 1.0
	if target != null and memory.has(BotSense.key(target)):
		var m: Dictionary = memory[BotSense.key(target)]
		var st: Variant = target.get("stats")
		var eh := float(st.get("wounds", 1)) / maxf(float(st.get("wounds_max", 1)), 1.0) if st is Dictionary else 1.0
		var d: float = here.distance_to(m["pos"])
		# Retreat when badly hurt (the personality's line), or as a caster out of points and hurt
		var dry := is_caster() and attack_choice(maxf(d, 4.0)).is_empty() and not BotSpells.spell_proof(seen_for(target))
		# an attacker running for the flag (fight_k < 1) is committed: it turns back only at the base line
		var line := float(persona["retreat_h"]) if fight_k >= 1.0 else minf(float(persona["retreat_h"]), 0.25)
		# hysteresis: once running it keeps running until clearly better (it doesn't turn round at every tick)
		var going: bool = str(goal.get("kind", "")) == "retreat"
		var margin := 0.15 if going else 0.0
		if (h < line + margin and eh > h + (0.0 if going else 0.15)) or (dry and h < 0.6 + margin and eh > h and fight_k >= 1.0):
			# The same place to run to while running (a fresh random one every decision flipped the way, e.g. between
			# two lifts several times a second)
			var keep_to: bool = going and here.distance_to(goal.get("pos", here)) > 2.0 and (goal["pos"] as Vector3).distance_to(m["pos"]) > d
			cands.append([70.0, {"kind": "retreat", "pos": goal["pos"] if keep_to else _away_from(m["pos"])}])
		else:
			cands.append([fight_k * float(persona["aggression"]) * (60.0 + 30.0 * (h - eh)) / (1.0 + d / 20.0), {"kind": "enemy", "pos": m["pos"]}])
	if heard_from != Vector3.INF and now - heard_at < 3000.0 and target == null:
		cands.append([25.0, {"kind": "look", "pos": heard_from}])
	if not cg.is_empty():
		cands.append([weigh(cg), cg])
	if goal.get("kind", "") == "wander" and not pilot.done(body):
		cands.append([6.0, goal])
	else:
		# A wander point away from the other bots (they gathered in one spot on Bloodpit)
		var wp: Vector3 = mgr.spread_point(rng, here, slot) if mgr.has_method("spread_point") else mgr.nav.random_point(rng, here)
		cands.append([5.0, {"kind": "wander", "pos": wp}])
	cands.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var g: Dictionary = cands[-1][1]
	var route := PackedVector3Array()
	var link: Dictionary = {}
	for c: Array in cands:
		var cg2: Dictionary = c[1]
		if cg2.get("kind", "") == "item" and float(_unreachable.get(int(cg2["holder"]), -INF)) > now:
			continue
		link = {}
		var round_to := Vector3.INF
		if cg2.get("kind", "") == "enemy" and target != null and BotSense.can_see(body, target, false, int(now)) \
				and not walk_clear(cg2["pos"]):
			round_to = corner_aim(cg2["pos"])
		if round_to != Vector3.INF:
			route = PackedVector3Array([round_to, cg2["pos"]])   # in sight past a corner the body catches: round it
		elif cg2.get("kind", "") == "enemy" and target != null and BotSense.can_see(body, target, false, int(now)) \
				and walk_clear(cg2["pos"]):
			route = PackedVector3Array([cg2["pos"]])   # in plain sight and a straight walk: straight at it
		else:
			if mgr.nav.links != null:
				mgr.nav.links.now_ms = now   # the crossings' press claims
			var pl: Dictionary = mgr.nav.plan(here, cg2["pos"], skips(), _way)
			route = pl["route"]
			link = pl["link"]
		if cg2.get("kind", "") == "item" and link.is_empty() and not reaches(route, cg2["pos"]):
			_unreachable[int(cg2["holder"])] = now + 20000.0   # no walkable way there now: not again for a while
			item_drops["no way"] = int(item_drops.get("no way", 0)) + 1
			_note_drop(cg2["pos"], "no way")
			continue
		g = cg2
		break
	var moved: bool = goal.is_empty() or g["kind"] != goal.get("kind") or (g["pos"] as Vector3).distance_to(goal.get("pos", Vector3.INF)) > 1.5
	goal = g
	if mgr.has_method("release_claims"):
		mgr.release_claims(slot)   # one claim per bot, the item it is going for
		if str(g.get("kind", "")) == "item":
			mgr.claim(int(g["holder"]), slot)
	if moved:
		_stuck_replans = 0
	_route_left -= 1000.0 / float(skill["decide_hz"])
	if ride != null and str(ride.phase) != "approach":
		pass   # waiting for, riding or pressing something: the route waits until that is done
	elif moved or _route_left <= 0.0 or pilot.stuck_count >= 3:
		_route_left = 1500.0
		if pilot.stuck_count >= 3:
			pilot.replan(mgr.nav, body, rng)
			_stuck_replans += 1
			if _stuck_replans >= GIVE_UP_REPLANS:
				_give_up()
		elif not moved and ride != null and str(ride.L.get("kind", "")) == "switch" \
				and not mgr.nav.links.mach.is_open(int(ride.L["door"])) and not mgr.nav.links.mach.is_running(int(ride.L["door"])):
			pass   # on the way to a switch for a door still shut: the errand stands (no re-planning it every 1.5 s)
		elif not link.is_empty():
			if ride == null or int(ride.L.get("i", -99)) != int(link["i"]):
				ride = BotRide.new(link, mgr.nav.links, now)
				_note("start %s %d" % [link["kind"], int(link.get("id", -1))])
			_way = int(link["i"])
			pilot.set_route(route, link["from"])
		else:
			var prev_i := int(ride.L.get("i", -99)) if ride != null else -99
			ride = null
			_way = -1
			var r2: PackedVector3Array = route if not route.is_empty() else mgr.nav.path(here, g["pos"])
			var dr: Dictionary = mgr.nav.links.door_on(r2, here, skips()) if mgr.nav.links != null else {}
			if not dr.is_empty() and not (dr["switch"] as Dictionary).is_empty():
				# A shut door on the way that a switch opens: press it first, then on through
				var sw: Dictionary = dr["switch"]
				if prev_i != -1000 - int(dr["door"]):
					_note("start switch %d for door %d" % [int(sw["id"]), int(dr["door"])])
				ride = BotRide.new({"kind": "switch", "i": -1000 - int(dr["door"]), "door": int(dr["door"]), "switch": sw,
					"from": sw["stand"]}, mgr.nav.links, now)
				pilot.set_route(mgr.nav.path(here, sw["stand"]), sw["stand"])
			else:
				pilot.set_route(r2, g["pos"])
	self_care(h)


## Two stuck replans on one errand: it is dropped (a person tries another way, then something else): the link or
## switch is skipped for a while, an item left alone, a guard spot picked afresh.
func _give_up() -> void:
	_stuck_replans = 0
	_note("give up %s" % (str(ride.L["kind"]) if ride != null else str(goal.get("kind", ""))))
	if ride != null and str(ride.phase) == "approach":
		_link_skip[int(ride.L.get("i", -1))] = now + LINK_SKIP_MS
		if str(ride.L["kind"]) == "switch":
			_link_skip[-100000 - int(ride.L["switch"]["id"])] = now + LINK_SKIP_MS
		ride = null
		_way = -2
	elif str(goal.get("kind", "")) == "item":
		_unreachable[int(goal["holder"])] = now + 20000.0
		item_drops["stuck"] = int(item_drops.get("stuck", 0)) + 1
		_note_drop(goal["pos"], "stuck")
	elif str(goal.get("kind", "")) == "guard":
		guard_spot = Vector3.INF
	_route_left = 0.0
	_decide_left = 0.0


## The harness: where item errands were dropped ("x,y,z|why" -> count), to find items bots can't get to.
var item_drop_spots := {}


func _note_drop(at: Vector3, why: String) -> void:
	var k := "%.0f,%.1f,%.0f|%s" % [at.x, at.y, at.z, why]
	item_drop_spots[k] = int(item_drop_spots.get(k, 0)) + 1


func _note(t: String) -> void:
	if t.begins_with("start "):
		note_counts[t] = int(note_counts.get(t, 0)) + 1
	if trace.is_empty() or trace[-1] != t:
		trace.append("%.1f %s" % [now / 1000.0, t])
		if mgr != null and bool(mgr.get("log_stuck")):
			print("BOTNOTE slot %d %.1f %s" % [slot, now / 1000.0, t])
	if trace.size() > 14:
		trace.pop_front()


## The links this bot leaves alone for now (failed lately).
func skips() -> Dictionary:
	for k: int in _link_skip.keys():
		if float(_link_skip[k]) <= now:
			_link_skip.erase(k)
	return _link_skip


## The machinery in use this frame: its intents, or {} while it only walks there (or there is none).
func _ride_tick(delta: float) -> Dictionary:
	if ride == null:
		return {}
	var o: Dictionary = ride.step(self, delta)
	if bool(ride.done):
		_note("%s %d: %s" % [ride.L["kind"], int(ride.L.get("id", ride.L.get("door", -1))), ",".join(ride.trace)])
		if bool(ride.failed):
			_link_skip[int(ride.L.get("i", -1))] = now + LINK_SKIP_MS
			if str(ride.L["kind"]) in ["drop", "jump"]:
				ride.L["fails"] = int(ride.L.get("fails", 0)) + 1   # shared by every bot (bot_links LEAP_FAILS)
			if str(ride.L["kind"]) == "switch":
				_link_skip[-100000 - int(ride.L["switch"]["id"])] = now + LINK_SKIP_MS
			if str(ride.L["kind"]) == "door" and str(goal.get("kind", "")) == "item":
				_unreachable[int(goal["holder"])] = now + 20000.0   # behind a door that won't open: something else
				item_drops["shut door"] = int(item_drops.get("shut door", 0)) + 1
				_note_drop(goal["pos"], "shut door")
		else:
			rides[str(ride.L["kind"])] = int(rides.get(str(ride.L["kind"]), 0)) + 1
		ride = null
		_route_left = 0.0
		_decide_left = 0.0   # a fresh plan from where it got to
		return o
	return o


## A flag goal's score by the personality: its flag weight on taking, carrying and bringing back flags.
func weigh(g: Dictionary) -> float:
	var k := float(persona.get("flag_k", 1.0)) if str(g.get("kind", "")) in ["flag", "capture", "return", "hold"] else 1.0
	return float(g.get("score", 50.0)) * k


## The route ends at the goal (a navmesh route to an unreachable spot stops at the nearest reachable point).
static func reaches(route: PackedVector3Array, to: Vector3) -> bool:
	if route.is_empty():
		return false
	var e: Vector3 = route[route.size() - 1]
	return Vector2(e.x - to.x, e.z - to.z).length() < 1.0 and absf(e.y - to.y) < 1.2


## How much a holder's items are worth to this bot now.
func item_desire(items: Array, h: float) -> float:
	var want := 0.0
	var inv: RefCounted = body.inventory
	for it: Dictionary in items:
		var t := int(it.get("type", -1))
		if t == 15:   # a potion (items.gd type 15)
			if int(it.get("potion", 0)) == CURE_HEALTH:
				want += 15.0 + 120.0 * maxf(0.75 - h, 0.0)
			elif int(it.get("potion", 0)) == SP_POTION and needs_sp():
				want += 10.0 + 90.0 * (1.0 - sp_share())
			else:
				want += 8.0
		elif Items.is_weapon(it) and inv.can_use(it):
			var cur: float = BotBody.weapon_value(body, inv.weapon) if inv.weapon != null else BotBody.bare_value(body)
			var v := BotBody.weapon_value(body, it)
			if v > cur * 1.1:
				want += minf(50.0 * (v / maxf(cur, 1.0) - 1.0) + 10.0, 60.0)
			elif t in BOW_TYPES and not has_bow() and bow_worth(it):
				want += 25.0   # : a bow for the switch slot, for enemies out of reach
		elif t == Items.ARROWS:
			if has_bow():
				var left := int((inv.worn[Items.ARROWS] as Dictionary).get("qty", 0)) if inv.worn.has(Items.ARROWS) else 0
				want += 30.0 + (25.0 if left < ARROWS_LOW else 0.0)
			else:
				want += 4.0
		elif t in Items.ARMOUR_SLOTS and inv.can_use(it):
			var worn: Variant = inv.worn.get(t)
			if worn == null or BotBody.armour_value(it) > BotBody.armour_value(worn):
				want += 20.0
		else:
			want += 1.0
	return want


## A bow in hand, in the switch slot or in the pack.
func has_bow() -> bool:
	var inv: RefCounted = body.inventory
	for w: Variant in [inv.weapon, inv.alternate]:
		if w is Dictionary and int((w as Dictionary).get("type", -1)) in BOW_TYPES:
			return true
	return inv.items.any(func(it: Dictionary) -> bool: return int(it.get("type", -1)) in BOW_TYPES and inv.can_use(it))


## A bow is worth shooting for this bot: it hits for at least BOW_WORTH of its blade (Missile against its blade's
## skill), arrows or not.
func bow_worth(bow: Dictionary) -> bool:
	var blade: Variant = body.inventory.weapon
	if blade is Dictionary and int((blade as Dictionary).get("type", -1)) in BOW_TYPES:
		blade = body.inventory.alternate
	var cur: float = BotBody.weapon_value(body, blade) if blade is Dictionary else BotBody.bare_value(body)
	var k := 1.0 + ArrowProjectile.PVP_DAMAGE if body.pvp_bows else 1.0
	return BotBody.weapon_value(body, bow, false) * k >= BOW_WORTH * cur


## : the switch key in a fight, as a person uses it: the bow in the switch slot comes up for an enemy BOW_FAR_M or more
## away (no spell to cast at it, arrows worn, a bow worth it), and the blade comes back for one within BOW_NEAR_M or
## with the arrows gone. A switch takes 2 s (player.gd switch_weapon), 1 s under PVP BOWS: not again for switch_gap_ms.
## The time between two switches: the switch itself (2 s, or the PvP bow's 1 s) and a second more.
func switch_gap_ms() -> float:
	return SWITCH_GAP_MS - 2000.0 * (1.0 - float(body.bow_switch_k()))


func want_switch(d: float) -> bool:
	if body.combat.weapon_type != _switch_type:
		if _switch_type != -2:
			_switch_at = now   # the weapon changed: the gap runs from here (a press is held until the switch takes)
			weapon_switches += 1
		_switch_type = int(body.combat.weapon_type)
	if now - _switch_at < switch_gap_ms() or body.combat.busy() or not body.caster.readied.is_empty():
		return false
	var inv: RefCounted = body.inventory
	var alt: Variant = inv.alternate
	if not (alt is Dictionary) or not inv.can_use(alt):
		return false
	var bow_up: bool = body.combat.missile.is_bow(int(body.combat.weapon_type))
	var alt_bow: bool = int((alt as Dictionary).get("type", -1)) in BOW_TYPES
	var arrows: bool = body.combat.missile.has_arrows()
	if not bow_up and alt_bow:
		return arrows and d >= BOW_FAR_M and bow_worth(alt) and attack_choice(d).is_empty()
	if bow_up and not alt_bow:
		return d <= BOW_NEAR_M or not arrows
	return false


func _away_from(p: Vector3) -> Vector3:
	var best: Vector3 = body.global_position
	var best_d := -1.0
	for i in 6:
		var q: Vector3 = mgr.nav.random_point(rng, body.global_position)
		var d := q.distance_to(p) - 0.5 * q.distance_to(body.global_position)
		if d > best_d:
			best_d = d
			best = q
	return best


## Drink a heal potion or cast Cure Health when hurt; buffs when a fight starts.
func self_care(h: float) -> void:
	var c: RefCounted = body.caster
	if not c.readied.is_empty() or float(c.cast_ms) >= 0.0:
		return
	var sp := int(body.stats.get("spell_points", 0))
	if h < 0.5:
		if c.book.has(CURE_HEALTH) and heal_left <= 0.0 and sp >= int(c.make_spell(CURE_HEALTH).get("cost", 9999)):
			if c.ready_spell(CURE_HEALTH):   # caster delivery: takes effect at once (spell_caster.gd)
				heal_left = HEAL_GAP_MS
			return
		if _drink_left <= 0.0:
			for it: Dictionary in body.inventory.items:
				if int(it.get("type", -1)) == 15 and int(it.get("potion", 0)) == CURE_HEALTH:
					body.use_item(it)
					_drink_left = 1500.0
					return
	if _drink_left <= 0.0 and needs_sp() and sp_share() < 0.2:
		for it: Dictionary in body.inventory.items:
			if int(it.get("type", -1)) == 15 and int(it.get("potion", 0)) == SP_POTION:
				body.use_item(it)
				_drink_left = 1500.0
				return
	if stealth_care(sp):
		return
	if target != null and sees_target():
		var dist: float = body.global_position.distance_to((target as Node3D).global_position)
		var keep := reserve() + 2 * cheapest_attack()   # a buff never spends the next two attacks
		for id: int in BUFFS:
			if id == SHIELD_SPELL and shield_left > 0.0:
				continue
			if c.book.has(id) and buff_due(id, _buff_used.has(id), int(body.stats.get("shield", 0)), dist):
				var cost := int(c.make_spell(id).get("cost", 9999))
				if sp >= cost + maxi(keep, 20):
					_buff_used[id] = true
					if id == SHIELD_SPELL:
						shield_left = SHIELD_GAP_MS
					c.ready_spell(id)
					return


## Whether buff `id` is due: Shield whenever its damage soak (stats "shield", spells.gd) is used up and an enemy is in
## sight, at any range, again and again; another buff once a life, from more than 5 m.
static func buff_due(id: int, used: bool, shield_left: int, dist: float) -> bool:
	if id == SHIELD_SPELL:
		return shield_left <= 0
	return not used and dist > 5.0


## : SPRINT, SKILLED skill up, as a person uses it: to close in on a far enemy it will fight up close, on a
## flag run (to the enemy flag, carrying it home, after a carrier), and to get away when hurt. It stops in melee
## reach before a blow (the weapon comes back up at the readying speed), never on a lift or ride, and paces the meter
## (player.gd `stamina` 0..1 once it exists): no start under SPRINT_START, a stop at SPRINT_STOP unless fleeing.
const SPRINT_FAR_M := 12.0
const SPRINT_MELEE_M := 4.5              # closer than this: walking, the weapon up for the blow
const SPRINT_START := 0.4
const SPRINT_STOP := 0.15
const SPRINT_OUT_START := 0.8             # to the enemy flag: from a near-full meter, down to half
const SPRINT_OUT_STOP := 0.5
const SPRINT_CARRY_START := 0.25          # home with the flag: any meter player.gd lets it start on
const SPRINT_CHASE_START := 0.7           # after a carrier: a good meter only, and some kept
const SPRINT_CHASE_STOP := 0.35
const SPRINT_WARY_M := 15.0               # a flag run walks, weapon up, with an enemy seen this near lately
var sprint_ms := 0.0                     # tests, the harness: time spent sprinting


## A bot has nothing to set up: once it wants to move (after its reaction time) it presses attack once, as a person
## would to get going. Without this every respawn cost a bot 10 s standing still, and CTF attackers, who die most,
## stopped capturing.
var _shield_ms := 0.0


func _leave_spawn_shield(delta: float) -> void:
	var sh: Variant = body.get("spawn_shield_ms")
	if sh == null or float(sh) <= 0.0 or bool(body.get("spawn_shield_locked")) or bool(body.dead):
		_shield_ms = 0.0
		return
	_shield_ms += delta * 1000.0
	var mv: Vector2 = body.intents.get("move", Vector2.ZERO)
	if _shield_ms >= float(skill["reaction_ms"]) and (mv.length() > 0.1 or body.intents.has("swing")):
		body.intents["swing"] = Vector2.ZERO   # the press only ends the shield (player.gd _shield_attack_presses)


## An enemy seen lately (memory) within `m` metres: a flag runner walks there with its weapon up.
func _enemy_near(m: float) -> bool:
	for k: int in memory:
		var e: Dictionary = memory[k]
		if e.has("pos") and body.global_position.distance_to(e["pos"]) < m:
			return true
	return false


func sprint_wanted(i: Dictionary) -> bool:
	if not bool(skill.get("sprint", false)) or hold or bool(body.dead):
		return false
	if ride != null and str(ride.phase) != "approach":
		return false
	var mv: Vector2 = i.get("move", Vector2.ZERO)
	if mv.y < 0.5 or i.has("swing") or i.get("use", false) or i.get("switch_weapon", false):
		return false   # a sprint puts the switch off (player.gd): the switch first
	var kind := str(goal.get("kind", ""))
	var fleeing := kind == "retreat" and target != null and BotSense.alive(target)
	var d := INF
	if target != null and BotSense.alive(target):
		d = body.global_position.distance_to((target as Node3D).global_position)
	var want := fleeing
	var now_on := bool(body.get("sprinting"))
	if kind == "enemy" and d < INF and (d > SPRINT_FAR_M or now_on):
		want = mode() == "melee"   # started beyond 12 m, on until reach; a caster or archer in range shoots instead
	elif kind in ["flag", "capture"]:
		# to the enemy flag, home with it, or after its carrier ("chase"); not with an enemy seen lately within 15 m it
		# would have to fight (a sprint puts the weapon away: caught holstered it lost); after a carrier only to close in
		want = kind == "capture" or not _enemy_near(SPRINT_WARY_M)   # with the flag: away from everyone, as fleeing
		if goal.has("chase"):
			want = d > SPRINT_FAR_M or (now_on and d > SPRINT_MELEE_M)   # after a carrier: to close in, as on an enemy
	if not fleeing and d < SPRINT_MELEE_M:
		want = false
	var st: Variant = body.get("stamina")
	var meter := float(st) if st != null else 1.0
	var outbound: bool = kind == "flag" and not goal.has("chase")
	var start_at := SPRINT_START
	var stop_at := SPRINT_STOP
	if outbound:
		start_at = SPRINT_OUT_START
		stop_at = SPRINT_OUT_STOP
	elif kind == "capture":
		start_at = SPRINT_CARRY_START
	elif goal.has("chase"):
		start_at = SPRINT_CHASE_START
		stop_at = SPRINT_CHASE_STOP
	if want and not now_on and meter < start_at:
		want = false
	if want and now_on and meter < stop_at and not fleeing:
		want = false
	if want and now_on:
		sprint_ms += 1000.0 / 60.0
	return want


## Cast a stealth spell when it helps now (see STEALTH); true when one was cast.
func stealth_care(sp: int) -> bool:
	if now - _stealth_at < STEALTH_MS or hidden_now():
		return false
	var why := ""
	var keep := reserve()
	var kind := str(goal.get("kind", ""))
	if kind == "retreat" and target != null and BotSense.alive(target):
		why = "escape"
		keep = 0   # getting away comes first
	elif kind == "enemy" and target != null and BotSense.alive(target):
		var d: float = body.global_position.distance_to((target as Node3D).global_position)
		if d > AMBUSH_M.x and d < AMBUSH_M.y and not BotSense.can_see(target as Node3D, body as Node3D, true, int(now), false):
			why = "ambush"   # it hasn't seen this bot (facing away or behind cover): close in unseen, strike first
			keep += cheapest_attack()
	elif kind == "flag" and role == "attack":
		why = "run"
	if why == "":
		return false
	var c: RefCounted = body.caster
	for id: int in STEALTH:
		if c.book.has(id) and sp >= int(c.make_spell(id).get("cost", 9999)) + keep:
			if c.ready_spell(id):
				_stealth_at = now
				stealth_casts[why] = int(stealth_casts.get(why, 0)) + 1
				return true
	return false


## Invisible, or under Chameleon / Shadow, now.
func hidden_now() -> bool:
	return BotSense.flags_of(body) & (Spells.F_INVISIBILITY | Spells.F_CHAMELEON | Spells.F_SHADOW) != 0


# --- acting -------------------------------------------------------------------------------------------------------

func act(delta: float) -> Dictionary:
	var out := _act_now(delta)
	# under the surface (fighting, riding, a knock into the deep end): MOVE UP to the float depth (water.gd); the
	# player's body stays where it is in water without it, and a bot never pressed it (bloodpit)
	if bool(body.get("in_water")) and float(body.global_position.y) < Water.float_feet(Water.level) - 0.05:
		out["vertical"] = 1.0
	return out


func _act_now(delta: float) -> Dictionary:
	_strafe_left -= delta * 1000.0
	_aim_left -= delta * 1000.0
	_cast_left -= delta * 1000.0
	_use_left -= delta * 1000.0
	_drink_left -= delta * 1000.0
	heal_left -= delta * 1000.0
	shield_left -= delta * 1000.0
	if _strafe_left <= 0.0:
		_strafe_left = rng.randf_range(350.0, 1200.0)
		if rng.randf() < float(skill["strafe"]):
			_strafe = -_strafe
	if _aim_left <= 0.0:
		_aim_left = 500.0
		var e := deg_to_rad(float(skill["aim_deg"]))
		_aim_err = Vector2(rng.randfn(0.0, e), rng.randfn(0.0, e * 0.6))
	# a flag carrier, and an attacker running for the enemy flag, fight only what blocks them
	var reach := 18.0
	if goal.get("kind", "") == "capture":
		reach = 3.0
	elif goal.get("kind", "") == "flag" and role == "attack" and not goal.has("chase"):
		reach = RUN_REACH if now >= run_on_until else 0.0
	# At a lift (waiting, boarding, riding) a bot fights whoever it sees, whatever its errand
	var at_lift: bool = ride != null and str(ride.L.get("kind", "")) == "lift" and str(ride.phase) in ["wait", "board", "ride"]
	if at_lift:
		reach = 18.0
	var fighting: bool = target != null and sees_target() and reacted() \
		and (at_lift or goal.get("kind", "") in ["enemy", "flag", "guard", "escort", "capture", "hold", "return", "item", "look"]) \
		and body.global_position.distance_to((target as Node3D).global_position) < reach
	if fighting and reach == RUN_REACH:
		# a blocker stands ahead, between the attacker and its flag; one behind or beside is left behind
		var to_t: Vector3 = (target as Node3D).global_position - body.global_position
		var to_g: Vector3 = (goal["pos"] as Vector3) - body.global_position
		fighting = Vector2(to_t.x, to_t.z).normalized().dot(Vector2(to_g.x, to_g.z).normalized()) > 0.3
		if fighting and engaged_ms > RUN_FIGHT_MS:
			run_on_until = now + RUN_ON_MS
			fighting = false
	var riding := _ride_tick(delta)
	_watch_stuck(delta, riding.is_empty() and not fighting)
	_watch_stall(delta, not fighting and not hold)
	if not riding.is_empty():
		if fighting and at_lift and ride != null and not bool(ride.pressing):
			# fight from where the ride has it: waiting it may step out to fight; boarding it keeps the ride's steps
			# onto the platform; riding, its fight steps only where they keep it on the platform
			engaged_ms += delta * 1000.0
			var f := fight(delta)
			if str(ride.phase) == "board":
				f["move"] = riding.get("move", Vector2.ZERO)
			elif str(ride.phase) == "ride":
				var mv: Vector2 = f.get("move", Vector2.ZERO)
				var y := float(body.yaw)
				var dir := Vector3(-sin(y), 0, -cos(y)) * mv.y + Vector3(cos(y), 0, -sin(y)) * mv.x
				if mv.length() < 0.05 or not mgr.nav.links.inside_platform(int(ride.L["id"]), body.global_position + dir.normalized() * 0.3):
					f["move"] = riding.get("move", Vector2.ZERO)
			f.erase("jump")
			return f
		engaged_ms = 0.0
		return riding
	if fighting:
		engaged_ms += delta * 1000.0
		return fight(delta)
	engaged_ms = 0.0
	if _door_check(delta):
		return {"move": Vector2.ZERO}   # a shut door just ahead: opening it starts next frame (_ride_tick)
	var out: Dictionary = pilot.steer(body, delta, NAN, rng)
	out["pitch_delta"] = clampf(-float(body.pitch), -0.05, 0.05)
	if goal.get("kind", "") == "item" and body.global_position.distance_to(goal["pos"]) < PICK_M:
		_pick_ms += delta * 1000.0   # stands at it a moment, as a person opens the inventory
		out["move"] = Vector2.ZERO
		out.erase("jump")
		if _pick_ms >= PICK_PAUSE_MS:
			_pick_ms = 0.0
			mgr.take_holder(slot, int(goal["holder"]))
			goal = {}
			if mgr.has_method("release_claims"):
				mgr.release_claims(slot)
	elif goal.get("kind", "") in ["flag", "capture", "return"] and body.global_position.distance_to(goal["pos"]) < 1.6:
		_pick_ms = 0.0
		mgr.flag_touch(self)
	else:
		_pick_ms = 0.0
	if pilot.stuck_count >= 1 and _use_left <= 0.0 and door_ahead():
		out["use"] = true   # the player's own use click on a door in front (level machinery)
		_use_left = 1200.0
	return out


## (Bloodpit): a shut door on the way is opened as a person does, before walking into it: the route just ahead crosses
## a hand door (bot_links.gd hand_door_ahead) -> a "door" ride (bot_ride.gd): click it (or bump an auto door), wait
## while it opens, walk on. Before, a bot only clicked a door after standing stuck at it. Checked every DOOR_CHECK_MS
## while walking; true when a ride started.
const DOOR_CHECK_MS := 100.0
var _door_left := 0.0


func _door_check(delta: float) -> bool:
	_door_left -= delta * 1000.0
	if _door_left > 0.0 or ride != null or mgr == null or mgr.nav == null or mgr.nav.links == null:
		return false
	_door_left = DOOR_CHECK_MS
	var bl: RefCounted = mgr.nav.links
	var here: Vector3 = body.global_position
	var id: int = bl.hand_door_ahead(here, pilot.ahead(), skips())
	if id < 0:
		return false
	var hd: Dictionary = bl.hand_doors[id]
	var bb: AABB = hd["aabb"]
	var aim := Vector3(bb.get_center().x, clampf(here.y + PC.EYE_HEIGHT, bb.position.y + 0.1, bb.end.y - 0.1), bb.get_center().z)
	ride = BotRide.new({"kind": "door", "i": -2000 - id, "id": id, "door": id, "touch": hd["touch"], "aabb": bb, "aim": aim, "from": here},
		bl, now)
	ride._go("open", now)
	_note("start door %d" % id)
	return true


## The stuck watch: walking (not fighting, riding or held) without leaving a STUCK_R circle for STUCK_MS is one stuck
## event (counted once per spell).
func _watch_stuck(delta: float, walking: bool) -> void:
	if not walking or hold or pilot.done(body) or not (body as CharacterBody3D).is_on_floor() and _sw_at == Vector3.INF:
		_sw_at = Vector3.INF
		_sw_ms = 0.0
		_sw_counted = false
		return
	var p: Vector3 = body.global_position
	if _sw_at == Vector3.INF or p.distance_to(_sw_at) > STUCK_R:
		_sw_at = p
		_sw_ms = 0.0
		_sw_counted = false
		return
	_sw_ms += delta * 1000.0
	if _sw_ms > STUCK_MS and not _sw_counted:
		_sw_counted = true
		stuck_events += 1
		stuck_log.append({"t": now / 1000.0, "at": p, "goal": str(goal.get("kind", "")), "to": goal.get("pos", Vector3.ZERO),
			"next": pilot.next_point(body), "route": pilot.route.size(), "i": pilot._i, "ride": str(ride.L.get("kind", "")) if ride else ""})
		if stuck_log.size() > 8:
			stuck_log.pop_front()
		if mgr != null and bool(mgr.get("log_stuck")):
			print("BOTSTUCK slot %d %s" % [slot, str(stuck_log[-1])])


func _watch_stall(delta: float, free: bool) -> void:
	_watch_lost(delta)
	var p: Vector3 = body.global_position
	if not free or _st_at == Vector3.INF or p.distance_to(_st_at) > STALL_R:
		_st_at = p
		_st_ms = 0.0
		return
	_st_ms += delta * 1000.0
	if _st_ms > STALL_MS:
		_st_ms = 0.0
		_st_at = p
		stall_events += 1
		if mgr != null and bool(mgr.get("log_stuck")):
			print("BOTSTALL slot %d %s" % [slot, str({"t": now / 1000.0, "at": p, "goal": str(goal.get("kind", "")),
				"to": goal.get("pos", Vector3.ZERO), "ride": str(ride.L.get("kind", "")) if ride else "",
				"phase": str(ride.phase) if ride else ""})])
		if not _pocket_out():
			_unstick(true)


## Stalled on a walk-mesh pocket no island reaches (a hollow with no way out on foot or by any link: the route ends at
## its nearest point to the goal and the bot stands there; the unstick only moved it about the pocket): put back on the
## nearest floor of a known island, as the unstick does.
func _pocket_out() -> bool:
	if mgr == null or mgr.get("nav") == null or mgr.nav.links == null:
		return false
	var here: Vector3 = body.global_position
	var s: Vector3 = mgr.nav.snap(here)
	if Vector2(s.x - here.x, s.z - here.z).length() > 1.0 or absf(s.y - here.y) > 0.8:   # off the walk mesh: the unstick
		return false
	var to: Vector3 = mgr.nav.links.pocket_exit(s)
	if to == Vector3.INF:
		return false
	body.teleport_to(to + Vector3(0, 0.2, 0))
	unsticks += 1
	_st_at = Vector3.INF
	_route_left = 0.0
	pilot.set_route(PackedVector3Array(), Vector3.INF)
	_note("pocket %s -> %s" % [str(here.snapped(Vector3.ONE * 0.01)), str(to.snapped(Vector3.ONE * 0.01))])
	return true


## Bloodpit: a body crossing the level's faces or hanging in the air (bot_body.gd lost) for LOST_MS, or stalled inside
## a solid, is put back on the walk (bot_body.gd unstick) and its route made afresh.
var unsticks := 0                         # tests, the harness
var _lost_ms := 0.0
var _lost_check_ms := 0.0
const LOST_MS := 2000.0
const LOST_CHECK_MS := 500.0


var _lost_at := Vector3.INF


func _watch_lost(delta: float) -> void:
	_lost_check_ms += delta * 1000.0
	if _lost_check_ms < LOST_CHECK_MS:
		return
	# wedged: falling (gravity has built up) but not moving and not on a floor, e.g. a prism's corner on a shaft's lip
	var p: Vector3 = body.global_position
	var wedged: bool = _lost_at != Vector3.INF and p.distance_to(_lost_at) < 0.02 \
		and (body as CharacterBody3D).velocity.y < -2.0 and not (body as CharacterBody3D).is_on_floor()
	_lost_at = p
	if wedged or BotBody.lost(body):
		_lost_ms += _lost_check_ms
		if _lost_ms >= LOST_MS:
			_unstick(false, wedged)
	else:
		_lost_ms = 0.0
	_lost_check_ms = 0.0


func _unstick(deep := false, wedged := false) -> void:
	_lost_ms = 0.0
	if mgr == null or mgr.get("nav") == null:
		return
	var from: Vector3 = body.global_position
	var to: Vector3 = BotBody.unstick(body, mgr.nav, deep, wedged)
	if to == Vector3.INF:
		return
	unsticks += 1
	_st_at = Vector3.INF
	_route_left = 0.0
	pilot.set_route(PackedVector3Array(), Vector3.INF)
	_note("unstick %s -> %s" % [str(from.snapped(Vector3.ONE * 0.01)), str(to.snapped(Vector3.ONE * 0.01))])


## A door or switch body straight ahead within reach (the crosshair's first hit).
func door_ahead() -> bool:
	var a: Vector3 = body.global_position + Vector3(0, PC.EYE_HEIGHT, 0)
	var y := float(body.yaw)
	var b := a + Vector3(-sin(y), 0, -cos(y)) * 1.5
	var hit: Dictionary = body.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(a, b, 1, [body.get_rid()]))
	if hit.is_empty():
		return false
	var c: Object = hit["collider"]
	if c != null and c.has_meta("object_id") and mgr != null and mgr.nav != null and mgr.nav.links != null \
			and mgr.nav.links.mach != null and mgr.nav.links.mach.is_open(int(c.get_meta("object_id"))):
		return false   # resting open: a click would shut it again in the bot's face
	return c != null and (c.has_meta("object_id") or str(c.get("name")).begins_with("door"))


## : "bots get stuck on corners when pursuing". The eye's ray to a target can pass a corner the body
## (its width) catches: a straight approach only along a walk the body makes (bot_nav.gd clear_line, at its sides
## too), checked a few times a second.
var _wc_at := -INF
var _wc_to := Vector3.INF
var _wc_ok := true
const WALK_CHECK_MS := 250.0


func walk_clear(to: Vector3) -> bool:
	var nav: RefCounted = mgr.nav if mgr != null else null
	if nav == null or not nav.has_method("clear_line"):
		return true
	if now - _wc_at < WALK_CHECK_MS and _wc_to.distance_to(to) < 0.5:
		return _wc_ok
	_wc_at = now
	_wc_to = to
	_wc_ok = nav.clear_line(body.global_position, _short_of(body.global_position, to), 0.22)
	return _wc_ok


## `to` brought 0.6 m nearer `from`: the line's end off the target's own body (an actor stands across its centre).
static func _short_of(from: Vector3, to: Vector3) -> Vector3:
	var v := Vector3(to.x - from.x, 0, to.z - from.z)
	return to if v.length() < 0.7 else to - v.normalized() * 0.6


## A point a short walk off the straight line to `to`, from which the walk on to `to` is clear too (INF: none).
var _ca_at := -INF
var _ca := Vector3.INF


func corner_aim(to: Vector3) -> Vector3:
	if now - _ca_at < WALK_CHECK_MS and _ca != Vector3.INF and body.global_position.distance_to(_ca) > 0.3:
		return _ca
	_ca_at = now
	_ca = Vector3.INF
	var here: Vector3 = body.global_position
	var dir := Vector3(to.x - here.x, 0, to.z - here.z)
	var reach := minf(dir.length(), 2.0)
	dir = dir.normalized()
	for deg: float in [20.0, -20.0, 40.0, -40.0, 65.0, -65.0]:
		var q := here + dir.rotated(Vector3.UP, deg_to_rad(deg)) * reach
		if mgr.nav.clear_line(here, q, 0.22) and mgr.nav.clear_line(q, _short_of(q, to), 0.22):
			_ca = q
			break
	return _ca


func fight(delta: float) -> Dictionary:
	var m: Dictionary = memory[BotSense.key(target)]
	var tpos: Vector3 = (target as Node3D).global_position
	var here: Vector3 = body.global_position
	var d := Vector2(tpos.x - here.x, tpos.z - here.z).length()
	var weapon := mode()
	var aim := tpos + Vector3(0, 0.45, 0)
	if weapon != "melee":
		var speed := ArrowProjectile.SPEED * (ArrowProjectile.PVP_SPEED if body.pvp_bows else 1.0) if weapon == "bow" else Projectile.SPEED / 100.0
		var t := (aim - here).length() / speed
		aim += (m["vel"] as Vector3) * t * float(skill["lead"])
		if weapon == "bow":
			# Aim over the arrow's drop (arrow_projectile.gd arc_gravity)
			aim.y += 0.5 * ArrowProjectile.arc_gravity(int((body.stats.get("skills", {}) as Dictionary).get(19, 0))) * t * t
	var from := here + Vector3(0, LAUNCH_H if weapon != "melee" else PC.EYE_HEIGHT, 0)
	var want_yaw := MonsterMath.yaw_to(here, aim) + _aim_err.x * (1.0 if weapon != "melee" else 0.3)
	var flat := Vector2(aim.x - from.x, aim.z - from.z).length()
	var want_pitch := atan2(aim.y - from.y, maxf(flat, 0.1)) + _aim_err.y
	var out := {}
	var dy := pilot.turn_toward(float(body.yaw), want_yaw, delta)
	out["yaw_delta"] = dy
	out["pitch_delta"] = clampf(want_pitch - float(body.pitch), -pilot.turn_rate * delta, pilot.turn_rate * delta)
	var off := absf(wrapf(want_yaw - (float(body.yaw) + dy), -PI, PI))
	# movement: melee closes to just inside the reach; missiles keep 6-14 m; both strafe
	var fwd := 0.0
	# melee goes by the game's own distance (MonsterMath.dist3d, up to 12% over the true one off the axes), which
	# the blow is judged by; the true distance had a bot swinging from 0.9 m at a player 98 units away. It closes at
	# full speed until well inside the reach, so a target stepping back can't hold it at the edge.
	var dg := MonsterMath.dist3d(here, tpos) / 100.0
	if weapon == "melee":
		if ride != null and str(ride.phase) in ["board", "ride"]:
			fwd = clampf((dg - REACH_M * 0.75) * 2.5, -1.0, 1.0)   # on a platform: the gentle approach, not off its edge
		else:
			fwd = clampf((dg - REACH_M * 0.6) * 5.0, -1.0, 1.0)
		if body.combat.busy() and body.combat.state == 6 and dg < REACH_M * 0.6:
			fwd = -0.6   # backing off while the swing recovers, only from one standing close
	else:
		# A caster or an archer holds its range (the personality's), backing off from one who closes in
		var keep := keep_range()
		fwd = 1.0 if d > keep + 3.0 else (-1.0 if d < keep - 2.5 else 0.0)
		if goal.get("kind", "") in ["flag", "capture"] and role == "attack" and not goal.has("chase"):
			fwd = maxf(fwd, 0.0)   # running for (or home with) the flag: it shoots on the way, never gives ground
	var side := _strafe * float(skill["strafe"]) * (0.8 if d < 8.0 else 0.5)
	# : no attack without a line for it (bots were seen swinging at nothing): a blow needs the blow's own line
	# (blow_line), a shot or a cast the eye's; within 4 m a blocked line walks the route round as well
	var line := BotSense.can_see(body, target, false, int(now), false)
	var blow_ok := weapon != "melee" or blow_line(body, target)
	# perf: the sight line above is the same ray; only what conceals is added
	if (d > 4.0 and not (line and not BotSense.concealed(body, target, int(now)))) or (not line and not blow_ok):
		# no clear line: walk the route toward it
		return pilot.steer(body, delta, NAN, rng)
	out["move"] = Vector2(side, fwd)
	if fwd > 0.0 and d > 1.2 and not walk_clear((target as Node3D).global_position):
		# the eye sees past a corner the body's width catches: round it by a side step that walks clear to the
		# target, else by the route
		var round_to := corner_aim((target as Node3D).global_position)
		if round_to == Vector3.INF:
			return pilot.steer(body, delta, NAN, rng)
		var rel := wrapf(MonsterMath.yaw_to(body.global_position, round_to) - (float(body.yaw) + dy), -PI, PI)
		out["move"] = Vector2(-sin(rel), cos(rel)) * fwd
	if want_switch(d):
		out["switch_weapon"] = true
	match weapon:
		"melee":
			if dg <= REACH_M and off < ARC_RAD * 0.8 and not body.combat.busy():
				if blow_ok:
					out["swing"] = swing_drag()
				elif not body.combat.get("_queued"):
					blind_swings += 1   # the harness: a swing held back for a wall between
		"bow":
			if off < 0.08 and line:
				out["swing"] = Vector2.ZERO   # a click: the bow fires when drawn (missile.gd try_fire)
		"spell":
			var c: RefCounted = body.caster
			if c.readied.is_empty():
				if _cast_left <= 0.0 and float(c.cast_ms) < 0.0:
					var ch := attack_choice(d)
					if not ch.is_empty():
						set_element(int(ch["id"]), int(ch["element"]))
						c.ready_spell(int(ch["id"]))
					_cast_left = 400.0
			elif off < 0.06 and absf(want_pitch - float(body.pitch)) < 0.06 and line:
				out["use"] = true   # the left click launches the ready spell (spell_caster.gd click)
				_cast_left = 900.0
				shots += 1
	return out


## The melee blow's own line (player_combat.gd _hit_test): nothing solid between the feet + LOS_HEIGHT of the two.
static func blow_line(from: Node3D, to: Node3D) -> bool:
	var up := Vector3(0, BLOW_LOS_H, 0)
	var q := PhysicsRayQueryParameters3D.create(from.global_position + up, to.global_position + up, 1)
	return from.get_world_3d().direct_space_state.intersect_ray(q).is_empty()


## "melee" | "bow" | "spell" for this fight: a spell it can pay for at range, or close up when its weapon hits for
## less; else the bow; else the weapon (out of spell points a caster fights on with what it has).
func mode() -> String:
	var c: RefCounted = body.caster
	if not c.readied.is_empty() and int(c.readied.get("delivery", 0)) == Spells.AT_RANGE:
		return "spell"
	var d: float = body.global_position.distance_to((target as Node3D).global_position)
	var ch := attack_choice(d)
	if not ch.is_empty() and (d > 3.0 or body.inventory.weapon == null or spell_value(ch) >= melee_value()):
		return "spell"
	if body.combat.missile.is_bow(int(body.combat.weapon_type)):
		return "bow"
	return "melee"


## The harmful spell it would cast now at `d_m` (0 none): the tests' and the report's short form.
func attack_spell(d_m := 8.0) -> int:
	return int(attack_choice(d_m).get("id", 0))


var _attacks: Array = []
var _attacks_at := -INF


## The book's attack spells (BotSpells.attacks), looked up twice a second (costs follow the skills).
func attacks() -> Array:
	if now - _attacks_at > 500.0 or now < _attacks_at:
		_attacks_at = now
		_attacks = BotSpells.attacks(body.caster, body.stats)
	return _attacks


## Spell points kept back: Cure Health's cost when the book has it.
func reserve() -> int:
	var c: RefCounted = body.caster
	return int(c.make_spell(CURE_HEALTH).get("cost", 0)) if c.book.has(CURE_HEALTH) else 0


func cheapest_attack() -> int:
	var lo := 0
	for a: Dictionary in attacks():
		lo = int(a["cost"]) if lo == 0 else mini(lo, int(a["cost"]))
	return lo


func sp_share() -> float:
	return float(body.stats.get("spell_points", 0)) / maxf(float(body.stats.get("spell_points_max", 1)), 1.0)


## A bot whose book has attacks it can pay for and who may drink spell-point potions.
func needs_sp() -> bool:
	return not castable().is_empty() and not bool(body.stats.get("no_spell_point_potions", false))


func seen_for(n: Node) -> Dictionary:
	return spell_seen.get_or_add(BotSense.key(n), {}) if n != null and is_instance_valid(n) else {}


func attack_choice(d_m: float) -> Dictionary:
	return BotSpells.choose(attacks(), int(body.stats.get("spell_points", 0)), reserve(), d_m, seen_for(target))


## A spell's worth per cast: its damage after an average save (Wil 50) and a miss now and then.
static func spell_value(ch: Dictionary) -> float:
	return float(ch.get("dmg", 0.0)) * 0.65 * 0.8


## The weapon's worth per swing: its mean damage x the skill's hit share (BotBody.weapon_value / 100).
func melee_value() -> float:
	var w: Variant = body.inventory.weapon
	return (BotBody.weapon_value(body, w) if w != null else BotBody.bare_value(body)) / 100.0


## The attacks it can pay for with a full pool, Cure Health's reserve kept.: the Warrior's and the Archer's Cause
## Damage costs more than their whole pool; counted, it made them casters forever out of points, who ran from any
## healthier enemy (decide's dry rule) and went for spell-point potions.
func castable() -> Array:
	var most := int(body.stats.get("spell_points_max", 0)) - reserve()
	return attacks().filter(func(a: Dictionary) -> bool: return int(a["cost"]) <= most)


## A bot that fights with spells first: its best attack it can pay for is worth more than its weapon.
func is_caster() -> bool:
	var best := 0.0
	for a: Dictionary in castable():
		best = maxf(best, spell_value(a))
	return best > 0.0 and best >= melee_value()


## The distance to hold in a fight: the personality's for a caster with points or an archer, else the reach.
func keep_range() -> float:
	var sp := int(body.stats.get("spell_points", 0))
	var bow: bool = body.combat.missile.is_bow(int(body.combat.weapon_type))
	if bow or (is_caster() and cheapest_attack() > 0 and sp >= cheapest_attack() + reserve()):
		return float(persona.get("range_m", 9.0))
	return REACH_M


## The spellbook bar's element field (Spells.cycle_element, a click at a time, as a person sets it).
func set_element(id: int, el: int) -> void:
	var t: Dictionary = body.caster.book.get(id, {})
	for i in BotSpells.ELEMENTS:
		if t.is_empty() or int(t.get("element", 0)) == el:
			break
		Spells.cycle_element(t)
	_attacks_at = -INF


## Its own missiles in flight: where each ended and the wound seen there become what it knows of that enemy.
func _track_shots() -> void:
	var lp: Variant = body.caster.last_projectile
	if is_instance_valid(lp) and lp != _last_proj:
		_last_proj = lp
		if target != null and is_instance_valid(target) and lp.get("caster") == body and not lp.get("trap"):
			var sh := {"proj": lp, "key": BotSense.key(target), "node": target, "element": int(lp.spell.get("element", 0)),
				"expected": BotSpells.expected_damage(lp.spell, int(body.caster.level_number)), "dealt": 0, "near": false, "ended": -1.0}
			lp.ended.connect(func(_why: String, at: Vector3) -> void:
				sh["ended"] = now
				sh["near"] = is_instance_valid(sh["node"]) and (sh["node"] as Node3D).global_position.distance_to(at) < 2.2)
			_shots.append(sh)
	for sh: Dictionary in _shots.duplicate():
		if float(sh["ended"]) >= 0.0 and now - float(sh["ended"]) > SHOT_SETTLE_MS:
			if bool(sh["near"]):
				BotSpells.note(spell_seen.get_or_add(int(sh["key"]), {}), int(sh["element"]), float(sh["expected"]), int(sh["dealt"]))
			_shots.erase(sh)
		elif float(sh["ended"]) < 0.0 and not is_instance_valid(sh["proj"]):
			_shots.erase(sh)


## A wound from one of its spells was seen on `victim` (bot_manager.gd's blow count).
func spell_dealt(victim: Node, n: int) -> void:
	if victim == null or not is_instance_valid(victim):
		return
	var k := BotSense.key(victim)
	for i in range(_shots.size() - 1, -1, -1):
		var sh: Dictionary = _shots[i]
		if int(sh["key"]) == k and (float(sh["ended"]) < 0.0 or now - float(sh["ended"]) <= SHOT_SETTLE_MS):
			sh["dealt"] = int(sh["dealt"]) + n
			return


## The drag for a swing: the sector with the best hit x damage for this skill's share, else a random one.
func swing_drag() -> Vector2:
	var tables: Dictionary = body.combat.tables
	var sector := rng.randi_range(0, 15)
	if not tables.is_empty() and rng.randf() < float(skill["best_sector"]):
		var sec: Dictionary = tables["sectors"]
		var best := -INF
		for k in 16:
			var v := (float(sec["hit"][k]) + 20.0) * float(sec["damage"][k])
			if v > best:
				best = v
				sector = k
	return drag_for(sector)


## A drag vector whose Combat.swing_sector is `sector` (its middle).
static func drag_for(sector: int) -> Vector2:
	var a := sector * 128 + 64   # 2048ths of a turn
	if a < 1024:
		var r := a * PI / 1024.0
		return Vector2(sin(r), cos(r)) * 150.0
	var r2 := (2047 - a) * PI / 1024.0
	return Vector2(-sin(r2), cos(r2)) * 150.0
