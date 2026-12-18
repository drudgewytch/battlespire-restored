extends RefCounted
## A monster's spells as GAME.EXE casts them (0x47645; numbers code unless marked assumed). The AI (monster_ai.gd)
## calls try_cast() from states 9, 8 and 0 when can_cast() holds:
## - 0x47645, every call: with its spell points below the maximum and the target holding a reflection pool, a
##   roll rand(1..100) under its Int stops it casting (+0x227 bit 0) until the AI clears that flag, every 120 game
##   frames (0x43F82; 30 a second, so 4 s).
## - Cooldown: at most one check per (100 - Int) x 10 ms; each check (pass or not) restarts it, and casts on
##   rand(0..100) < 25. The attack animation plays then (selector 1).
## - The spell: from the creature's alternate list on rand(1..100) < 20 when it has one, else its list (record
##   +0x74 / +0x78), one entry at random. The cost check uses the template's own delivery: short of it, its
##   spell points go to 0 and nothing is cast.
## - The element is fire for Fire Daedra (creature 8), ice for Frost Daedra (9), else rand(0..4) (modern: a
##   spell tied to one element keeps it, own_element); the impact
##   type is Any. A template that may change delivery goes by touch within 90 units, else at range; a fixed one
##   goes on the caster.
## - It is readied as the player's are (0x27AEB: the cost for the final delivery is checked and paid), then the
##   same cost is taken again (0x47976): a faithful quirk, so each cast costs twice.
## - Touch and caster-only casts go through 0x296C4: TWINKLE plays on the caster and the effect lands on the player
##   with no pool checks. A caster-only spell lands on the caster itself, a creature, so it does nothing (0x29771; the
##   network path that fixes the player's touch spells never runs for a monster's cast). Ranged casts launch a
##   projectile at the target (0x274BE), 50 units above the caster: 0x47645 makes the spell 40 units up (0xD65A2), but
##   readying it (0x27AEB) moves it to 50 (0xD5A3C), as for the player. A spawn's own spell list (+0x2E2 -> 0xFEDA8,
##   STRU 106) replaces the lists. Modern: it aims at the target's chest (HitBody.chest), and a spell at range is cast
##   only when its flight line from the launch point to that aim point is clear of the level (can_cast with the target,
##   try_cast); the AI chases on instead. The projectile spares its caster from a wall blast within the blast radius
##   (spell_projectile.gd caster_safe).

const Settings := preload("res://scripts/settings.gd")
const Spells := preload("res://scripts/spells.gd")
const Stealth := preload("res://scripts/stealth.gd")
const Projectile := preload("res://scripts/spell_projectile.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const BloodEffect := preload("res://scripts/blood_effect.gd")
const HitBody := preload("res://scripts/hit_body.gd")

const CAST_CHANCE := 25        # code (0x4770F): rand(0..100) < 25
const ALT_CHANCE := 20         # code (0x477C5): rand(1..100) < 20
const TOUCH_RANGE := 90        # code (0x47936): touch within 90 units
const LAUNCH_HEIGHT := 0.50    # code (0x27BF1, 0xD5A3C): 50 units above the caster (0xD65A2's 40 is overwritten)
const RETRY_MS := 4000.0       # code (0x43F82): +0x227 bit 0 cleared on every 120th game frame (30 a second)
const AIM_HEIGHT := 0.0        # code (0x2770F): aimed at the target's position itself, no height added
const FIRE_DAEDRA := 8         # code (0x478F2): creature +0x24E
const FROST_DAEDRA := 9        # code (0x478DD)
const TWINKLE_AT := 0.5        # assumed: the sparkle at half the caster's height (the call passes no offset)

var m: Node
var roll: Callable = func(lo: int, hi: int) -> int: return randi_range(lo, hi)
var clock_ms := 0.0            # the monster's game clock (0x421FBC)
var last_ms := 0.0             # last check (+0x256; assumed: 0 at spawn)
var stopped := false           # +0x227 bit 0: gave up casting at a reflection (until the next 120th frame)
var casts := 0                 # for tests: casts made
var sure_next := false         # the next cast skips the wait and the roll ...
var sure_at := 0.0             # ... once the clock reaches this (the talk's beat)
var last_spell: Dictionary = {}
var last_target: Node = null
var last_projectile: Node = null
static var level_number := 1   # the level's play number (0xDA43A), set by the level


func _init(monster: Node) -> void:
	m = monster


func tick(delta: float) -> void:
	var before := int(clock_ms / RETRY_MS)
	clock_ms += delta * 1000.0
	if int(clock_ms / RETRY_MS) != before:
		stopped = false


## The creature's lists from build/spells/spells.json: [list, alternate list] of spell ids. A spawn override's
## spell list (STRU 106 [8..12]) replaces both: a spell is drawn uniformly from it (0x47730-0x477A3).
func lists() -> Array:
	var ov: Variant = m.get("override")
	if ov is Dictionary and not ((ov as Dictionary).get("spells", []) as Array).is_empty():
		return [ov["spells"], []]
	var cs: Array = Spells.tables().get("creatures", [])
	var i: int = m.creature_type()
	if i < 0 or i >= cs.size():
		return [[], []]
	return [cs[i].get("spells", []), cs[i].get("spells_alt", [])]


## The creature's caster level (record +0x6C) for spell durations.
func caster_level() -> int:
	var cs: Array = Spells.tables().get("creatures", [])
	var i: int = m.creature_type()
	return int(cs[i].get("caster_level", 1)) if i >= 0 and i < cs.size() else 1


## The AI's gate (0x4424A, 0x44B23, 0x44D62): not given up, spell points not 0, the target in sight, and a list.
func can_cast(los: bool, target: Node = null) -> bool:
	if stopped or not los or int(m.stats.get("spell_points", 0)) == 0:
		return false
	if not _has_spells():
		return false
	return target == null or clear_shot(target)


func _has_spells() -> bool:
	var ov: Variant = m.get("override")
	if ov is Dictionary and not ((ov as Dictionary).get("spells", []) as Array).is_empty():
		return true   # code (0x465BE): an override with spells makes it a caster (+0x227 bit 2)
	var cs: Array = Spells.tables().get("creatures", [])
	var i: int = m.creature_type()
	if i < 0 or i >= cs.size():
		return false
	var c: Dictionary = cs[i]
	return not (c.get("spells", []) as Array).is_empty() or not (c.get("spells_alt", []) as Array).is_empty()


func aim_point(target: Node) -> Vector3:
	var to: Vector3 = (target as Node3D).global_position + Vector3(0, AIM_HEIGHT, 0)
	if not Settings.original_caster_aim():
		to.y += HitBody.chest(target)
	return to


## Modern: true when a spell launched at `target` now would fly clear of the level to its aim point. Always true in the
## original (Settings.original_caster_aim) and within touch range (no projectile).
func clear_shot(target: Node) -> bool:
	if Settings.original_caster_aim() or not m.is_inside_tree():
		return true
	if MonsterMath.dist3d(m.global_position, (target as Node3D).global_position) <= TOUCH_RANGE:
		return true
	var space: PhysicsDirectSpaceState3D = m.get_world_3d().direct_space_state
	return Projectile.sweep_in(space, m.global_position + Vector3(0, LAUNCH_HEIGHT, 0), aim_point(target)).is_empty()


## 0x47645. True when a spell was cast.
func try_cast(target: Node, attack_anim := true) -> bool:
	if target == null:
		return false
	if target.get("team") == m.team and not Settings.original_ally_casters():
		return false   # bug fix (Settings.original_ally_casters): never aimed at its own team; 0x47645 has no team test
	var st: Dictionary = m.stats
	var sp := int(st.get("spell_points", 0))
	var ts: Dictionary = target.get("stats") if target.get("stats") is Dictionary else {}
	if sp < int(st.get("spell_points_max", sp)) and int(ts.get("flags", 0)) & Spells.F_REFLECTION \
			and int(roll.call(1, 100)) < int(st["attributes"]["int"]):
		stopped = true
		return false
	if sure_next and clock_ms < sure_at:
		return false   # the talk's beat (monster_ai.gd attack_now)
	var sure := sure_next
	sure_next = false
	if not sure and clock_ms - last_ms <= float((100 - int(st["attributes"]["int"])) * 10):
		return false
	last_ms = clock_ms
	if not sure and int(roll.call(0, 100)) >= CAST_CHANCE:
		return false
	if not clear_shot(target):
		return false   # Modern: no spell into a wall (nothing spent, no animation)
	if attack_anim:
		m.sprite.play("attack", false)   # not from the decide state, whose idle set overwrites it (0x44E4B)
	var l := lists()
	var list: Array = l[0]
	if not (l[1] as Array).is_empty() and int(roll.call(1, 100)) < ALT_CHANCE:
		list = l[1]
	if not Settings.original_caster_wards():
		list = list.filter(func(id: Variant) -> bool: return int(id) != Spells.CURE_HEALTH)
	if list.is_empty():
		return false   # guard: the original indexes an empty list
	var t := Spells.template(int(list[int(roll.call(0, list.size() - 1))]))
	if t.is_empty():
		return false
	if sp < Spells.cost_for(t, st):
		st["spell_points"] = 0
		return false
	var s := t.duplicate(true)
	match m.creature_type():
		FROST_DAEDRA:
			s["element"] = Spells.ICE
		FIRE_DAEDRA:
			s["element"] = Spells.FIRE
		_:
			s["element"] = own_element(int(s.get("id", 0)), roll)
	s["impact"] = Spells.IMPACT_ANY
	if is_ward(int(s.get("id", 0))):
		s["delivery"] = Spells.CASTER
	elif int(s.get("delivery_rule", 0)) != 0:
		var d := MonsterMath.dist3d(m.global_position, target.global_position)
		s["delivery"] = Spells.AT_RANGE if d > TOUCH_RANGE else Spells.TOUCH
	else:
		s["delivery"] = Spells.CASTER
	var c := Spells.cost_for(s, st)
	s["cost"] = c
	s["caster"] = st
	last_spell = s
	last_target = target
	var cast := sp >= c
	if cast:   # 0x27AEB: checked and paid once ...
		st["spell_points"] = sp - c
		if int(s.get("delivery_rule", 0)) & Spells.RULE_HARMFUL:
			Stealth.reveal(st)   # a harmful cast reveals a Chameleon / Shadow creature for 3 s
		_deliver(s, target)
		casts += 1
	st["spell_points"] = int(st["spell_points"]) - c   # ... and taken again (0x47976), even when refused
	return cast


## 0x478DD rolls rand(0..4) for every creature but Fire / Frost Daedra, so a spell tied to one element (Poison) came in
## any of five and a poison resistance saved only one time in five. Modern: such a spell keeps its own element; the
## others (no element of their own: every template's +0x4D is 0) roll as the code.
const OWN_ELEMENT := {Spells.POISON: Spells.POISON_ELEMENT}


static func own_element(id: int, roll_fn: Callable) -> int:
	if not Settings.original_caster_elements() and OWN_ELEMENT.has(id):
		return int(OWN_ELEMENT[id])
	return int(roll_fn.call(0, 4))


## a creature's protective spells go on itself (Settings.original_caster_wards: at its opponent, whom they helped).
static func is_ward(id: int) -> bool:
	return Spells.WARDS.has(id) and not Settings.original_caster_wards()


## A creature's ward holds the spell's base magnitude, without the level's bonus: with it (level 7: 150-190, the pool
## ten times that) one cast would stop some 25 spells, and a spell-casting player could do nothing.
func _ward_size(s: Dictionary) -> int:
	var g: Dictionary = s["magnitude"]
	return int(roll.call(int(g["min"]), int(g["max"]))) * Spells.POOL_SCALE


func _deliver(s: Dictionary, target: Node) -> void:
	match int(s["delivery"]):
		Spells.CASTER, Spells.TOUCH:
			_twinkle()
			if is_ward(int(s.get("id", 0))):
				m.ward(int(s["id"]), _ward_size(s), Spells.duration_ms(s, caster_level()))
				return
			if int(s["delivery"]) == Spells.CASTER:
				return   # 0x29771: the target is the caster, a creature: no effect
			s["duration_ms"] = Spells.duration_ms(s, caster_level())
			s["magnitude_value"] = Spells.magnitude(s, level_number, roll)
			var nw: Node = m.net_world if m.get("net_world") != null else null
			if nw != null and nw.route_direct(s, target, m):
				return   # a touch on a remote player goes to its (InternalSpell 14)
			Projectile.affect(s, target, m, level_number, roll)
		_:
			var from: Vector3 = m.global_position + Vector3(0, LAUNCH_HEIGHT, 0)
			var to: Vector3 = aim_point(target)
			Sound.spell_launch(int(s.get("element", 0)), m)   # code (0x274BE, shared with the player's launch)
			if m.get("net_world") != null:
				m.net_world.monster_spell(m, s, from, to - from)   # MonsterSpell (0x6603F) on every client
			last_projectile = Projectile.launch(m.get_parent(), m, s, from, to - from, level_number, roll,
				caster_level())
			last_projectile.launch_steps(m.get_physics_process_delta_time())


func _twinkle() -> void:
	var cam: Camera3D = m.get_viewport().get_camera_3d() if m.is_inside_tree() else null
	var at: Vector3 = m.global_position
	var h: float = m.body_height() * TWINKLE_AT if m.has_method("body_height") else 0.5
	BloodEffect.spawn(m.get_parent(), at, cam.global_position if cam else at, h, "TWINKLE")
