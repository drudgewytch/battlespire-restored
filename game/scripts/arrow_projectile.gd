extends Node3D
## An arrow in flight (0x4A127), drawn with earrow.3d in its launch orientation
## (0x3D926). Each frame of world time:
## - gone when more than 3072 units (3D approximation) from the shooter's current position, before the move
## - 1600 units/s along its unit vector, no gravity
## - the wall segment test (both ends 30 units up, 0x2B7E3): blocked = deleted, no sound, nothing left. Engine fix: the
##   wall is tested first, and actors only on the part of the step before it (the original tests actors first, so an
##   arrow could hit through a wall within one step)
## - ten points along the step (old + dir x i x 160 x dt/1000, i = 0..9): the first actor within 80 units of its
##   origin, not the shooter, any team (0x2B502).

const MonsterMath := preload("res://scripts/monster_math.gd")
const Items := preload("res://scripts/items.gd")
const MagicItems := preload("res://scripts/magic_items.gd")
const Character := preload("res://scripts/character.gd")
const Spells := preload("res://scripts/spells.gd")
const Settings := preload("res://scripts/settings.gd")
const HitBody := preload("res://scripts/hit_body.gd")

const SPEED := 16.0            # code (0x4A1C5): 1600 units/s
const MAX_RANGE := 3072        # code (0x4A191)
const HIT_RANGE := 80          # code (0x2B502 argument)
const SAMPLES := 10            # code: i = 0..9
const SAMPLE_STEP := 1.6       # code: 160 x dt/1000 units per sample
const WALL_UP := 0.3           # code (0xD5B50): the segment is tested 30 units up
const HIT_SOUND := 432         # code (0x4A311)
const RECOVER_BELOW := 50      # code (0x4A2E3): rand(1..100) < 50 keeps the arrow
const IMMUNE_KIND := 10        # code (0x4A31x): creature kind 10 ...
const IMMUNE_LEVEL := 5        # ... on level number 5 takes no arrow damage (and gets no message)
const WORLD_LAYER := 1

var shooter: Node = null
var dir := Vector3.FORWARD
var arrow: Dictionary = {}
var info: Dictionary = {}
var origin := Vector3.ZERO
var gone := ""
var hit_target: Node = null    # for tests
var gravity := 0.0             # m/s^2 pulling the arrow down (0 = the original's straight line)
var speed := SPEED             # m/s: SPEED, or PVP_SPEED x it under PVP BOWS
var _vel := Vector3.ZERO
var _model: Node3D = null

## "Arrows should have an arc, that gets better with better marksmanship." The original flies straight (no gravity,
## 0x4A1C5). Modern: a pull of ARC_G x (1 - Missile / 125) m/s^2, so Missile 0 drops an arrow about 0.6 m over 10 m,
## Missile 50 about 0.35 m, Missile 100 about 0.12 m (twice the range: four times the drop).
## Settings.original_combat_feel = straight.
const ARC_G := 3.0


## (not original; PVP BOWS): a PvP shooter's arrow (the shot's "pvp", missile.gd from player.gd pvp_bows) flies
## PVP_SPEED x as fast, 24 m/s: 1 s to a perch 25 m off, where the original's 1.6 s let anyone walking step out of the
## line; the arc's pull stays the skill's. Creatures take the original's.
const PVP_SPEED := 1.5
const PVP_DAMAGE := 0.75


static func pvp_damage(d: int) -> int:
	return d + int(d * PVP_DAMAGE) if d > 0 else d


static func arc_gravity(missile_skill: int) -> float:
	if Settings.original_combat_feel():
		return 0.0
	return ARC_G * clampf(1.0 - float(missile_skill) / 125.0, 0.1, 1.0)


static func launch(parent: Node, by: Node, from: Vector3, direction: Vector3, arrow_item: Dictionary, shot: Dictionary) -> Node:
	var n: Node3D = load("res://scripts/arrow_projectile.gd").new()
	n.shooter = by
	n.dir = direction.normalized() if direction.length() > 0.0001 else Vector3.FORWARD
	n.arrow = arrow_item
	n.info = shot
	n.gravity = maxf(float(shot.get("gravity", 0.0)), 0.0)
	n.speed = SPEED * (PVP_SPEED if bool(shot.get("pvp", false)) else 1.0)
	n._vel = n.dir * n.speed
	n.add_to_group("arrow_projectile")   # bots see arrows in flight (bot_dodge.gd)
	parent.add_child(n)
	n.global_position = from
	n.origin = from
	n._add_model()
	return n


func _add_model() -> void:
	var m: Node3D = Data.load_glb(Data.build_dir.path_join("weapons/EARROW.glb"))
	if m == null:
		return
	add_child(m)
	_model = m
	_face()


func _face() -> void:
	if _model != null and absf(dir.dot(Vector3.UP)) < 0.999:
		_model.look_at(global_position + dir, Vector3.UP)


## Missile damage (0x4A3A2-0x4A485), integer steps truncating toward 0: d = roll x (100 + bonus) / 100, + the bow's
## material - 1 and the arrow's material - 1 (materials 1-10 as at item +0x33), + the Strength term (Short Bow
## (Str - 60)/5, Long Bow (Str - 70)/5, the crossbow none), - armour at the hit location. Can be <= 0.
static func damage(type: int, roll: int, dmg_bonus: int, bow_material: int, arrow_material: int, strength: int, armour: int) -> int:
	var d := roll * (100 + dmg_bonus) / 100
	d += bow_material - 1
	d += arrow_material - 1
	if type == 8:
		d += (strength - 60) / 5
	elif type == 9:
		d += (strength - 70) / 5
	return d - armour


## The recovery (0x4A2D4 -> 0x53EDD): with roll < 50 the arrow goes into the target's items, merged into a stack of the
## same material or added as a new one. A creature carrying nothing starts its list with it, so its death sack holds it
## (the original deletes the arrow then). True when kept.
static func recover(target: Node, arrow_item: Dictionary, roll: int) -> bool:
	if roll >= RECOVER_BELOW or target == null or target.get("carried") == null:
		return false
	var list: Array = target.carried
	for it: Dictionary in list:
		if int(it.get("type", -1)) == Items.ARROWS and int(it.get("material", -1)) == int(arrow_item.get("material", -2)):
			it["qty"] = int(it.get("qty", 1)) + 1
			return true
	var a := arrow_item.duplicate(true)
	a["qty"] = 1
	a["uid"] = Items.uid()
	list.append(a)
	return true


func _physics_process(delta: float) -> void:
	if gone != "":
		return
	step(delta)


func step(delta: float) -> void:
	var at: Vector3 = shooter.global_position if shooter != null and is_instance_valid(shooter) else origin
	if MonsterMath.dist3d(global_position, at) > MAX_RANGE:
		_end("range")
		return
	var old := global_position
	if gravity > 0.0:
		_vel.y -= gravity * delta
		dir = _vel.normalized()
		_face()
	var v := _vel.length() if gravity > 0.0 else speed
	var move := dir * v * delta
	var reach := move.length()
	var up := Vector3(0, WALL_UP, 0)
	var q := PhysicsRayQueryParameters3D.create(old + up, old + move + up, WORLD_LAYER)
	var wall := get_world_3d().direct_space_state.intersect_ray(q)
	if not wall.is_empty():
		reach = ((wall["position"] as Vector3) - up - old).length()
	var actors := get_tree().get_nodes_in_group("actors")   # once per step (perf)
	for i in SAMPLES:
		var dist := i * SAMPLE_STEP * delta * v / SPEED
		if dist > reach:
			break
		var a := _actor_at(old + dir * dist, actors)
		if a != null:
			global_position = old + dir * dist
			_hit(a)
			return
	if not wall.is_empty():
		_end("wall")
		return
	global_position = old + move


## Whether an arrow from `by` can hit `a` (0x2B502 walks the actor list and tests only the ethereal flag; dead
## creatures and creatures taken out of the level, node hidden, aren't in the port's list; Invisibility doesn't matter).
static func _target_ok(a: Node, by: Node) -> bool:
	if a == by or a.get("dead") == true or not (a.get("stats") is Dictionary) or (a.stats as Dictionary).is_empty():
		return false
	if a is Node3D and not (a as Node3D).visible:
		return false
	return not (Spells.is_player(a.stats) and int(a.stats.get("flags", 0)) & Spells.F_ETHEREAL)


## The code launches the arrow from the nocked arrow, 10 units right of and 10 behind the eye's foot and up to 12 below
## the eye (missile.gd launch_point), and flies it along the view, so it lands 10 cm right of and 12 cm under the
## crosshair at every range: a shot on the left half of a player's body (16 units each side) went by it. Modern: the
## arrow flies from the same point at what the crosshair is on, the first body (HitBody) or wall along the eye's line,
## or AIM_FAR off when there is none.
const AIM_FAR := 30.72      # the arrow's own range (MAX_RANGE)
const AIM_NEAR := 0.3       # closer than this the nocked arrow keeps the view's line


static func aim_dir(by: Node, from: Vector3, view: Vector3) -> Vector3:
	if Settings.original_combat_feel() or by == null or not by.is_inside_tree() or view.length() < 0.0001:
		return view
	var cam: Variant = by.get("cam")
	if not (cam is Node3D):
		return view
	var fwd := view.normalized()
	var to := aim_point(by, (cam as Node3D).global_position, fwd) - from
	return to.normalized() if to.length() > AIM_NEAR and to.normalized().dot(fwd) > 0.5 else view


## The first body (HitBody) or wall along `eye` + `fwd` x t, or AIM_FAR off when there is none.
static func aim_point(by: Node, eye: Vector3, fwd: Vector3) -> Vector3:
	var t := AIM_FAR
	var q := PhysicsRayQueryParameters3D.create(eye, eye + fwd * AIM_FAR, WORLD_LAYER)
	var w := (by as Node3D).get_world_3d().direct_space_state.intersect_ray(q)
	if not w.is_empty():
		t = eye.distance_to(w["position"])
	for a: Node in by.get_tree().get_nodes_in_group("actors"):
		if a is Node3D and _target_ok(a, by):
			var ta := _ray_body(a as Node3D, eye, fwd)
			if ta >= 0.0 and ta < t:
				t = ta
	return eye + fwd * t


## The manual says the "+" cursor (CURSOR held, or CURSOR TOGGLE) lets you "target missile weapons more accurately";
## GAME.EXE's shot always follows the heading (0x4A90E). Here the arrow flies from the nocked arrow at the 3D point
## under the pointer (`at`, a window position): the first body or wall on the pointer's ray, or AIM_FAR along it.
## Vector3.ZERO when there is no cursor aim (switch on, no camera, the point too close), so the caller keeps its own
## line.
static func cursor_dir(by: Node, from: Vector3, at: Variant) -> Vector3:
	if Settings.original_cursor_aim() or not (at is Vector2) or by == null or not by.is_inside_tree():
		return Vector3.ZERO
	var cam: Variant = by.get("cam")
	if not (cam is Camera3D) or not (cam as Camera3D).is_inside_tree():
		return Vector3.ZERO
	var c := cam as Camera3D
	var eye := c.project_ray_origin(at as Vector2)
	var fwd := c.project_ray_normal(at as Vector2).normalized()
	var to := aim_point(by, eye, fwd) - from
	return to.normalized() if to.length() > AIM_NEAR else Vector3.ZERO


## How far along the eye's line (`eye` + `fwd` x t) it passes nearest the body's axis while within the body; -1 when
## it misses the body.
static func _ray_body(a: Node3D, eye: Vector3, fwd: Vector3) -> float:
	var feet := a.global_position
	var d := Vector2(fwd.x, fwd.z)
	var dd := d.length_squared()
	if dd < 0.000001:
		return -1.0
	var rel := Vector2(feet.x - eye.x, feet.z - eye.z)
	var t := rel.dot(d) / dd
	if t <= 0.0 or (rel - d * t).length() > HitBody.radius(a):
		return -1.0
	var y := eye.y + fwd.y * t
	return t if y >= feet.y and y <= feet.y + HitBody.height(a) else -1.0


## The first actor within 80 units (original) or whose body the point touches (modern).
func _actor_at(point: Vector3, actors: Array) -> Node:
	var bodies := not Settings.original_hit_range()
	for a: Node in actors:
		if not _target_ok(a, shooter):
			continue
		var hit: bool = HitBody.touches(a as Node3D, point, HitBody.ARROW_RADIUS) if bodies \
				else MonsterMath.dist3d((a as Node3D).global_position, point) <= HIT_RANGE
		if hit:
			return a
	return null


func _hit(a: Node) -> void:
	hit_target = a
	if bool(info.get("visual", false)):
		_end("hit")   # another player's arrow, drawn only (its shooter owns the hit)
		return
	var rng: RandomNumberGenerator = info.get("rng", RandomNumberGenerator.new())
	var keep_roll := rng.randi_range(1, 100)
	var nw: Node = get_tree().get_first_node_in_group("net_world") if is_inside_tree() else null
	if nw == null or not nw.arrow_hit(a, arrow, keep_roll):
		recover(a, arrow, keep_roll)   # in a network game the host gives a kept arrow its id (ArrowStuck)
	Sound.play(HIT_SOUND, a)
	var immune: bool = a.has_method("creature_type") and a.creature_type() == IMMUNE_KIND and int(info.get("level_number", 1)) == IMMUNE_LEVEL
	if not immune and shooter != null and is_instance_valid(shooter):
		if shooter.has_signal("message"):
			shooter.message.emit(MagicItems.message("arrow_hits"))
		if shooter.has_method("reveal_cloak"):
			shooter.reveal_cloak()   # a landed arrow reveals a Chameleon / Shadow bearer for 3 s
		var type := int(info.get("type", 9))
		var wt: Array = _weapon_types()
		var lo := int(wt[type]["min"]) if type < wt.size() else 1
		var hi := int(wt[type]["max"]) if type < wt.size() else 1
		var r := rng.randi_range(lo, hi)
		var loc := Items.hit_location(rng.randi_range(0, 99))   # code: rolled for the armour lookup
		# a player target's armour at that location counts (creatures carry none); it was always 0
		var armour: int = int(a.armour_at(loc)) if a.has_method("armour_at") else Character.armour(a.stats)
		var d := damage(type, r, int(info.get("dmg_bonus", 0)), int(info.get("bow_material", 1)),
			int(arrow.get("material", 0)) + 1, int(info.get("str", 50)), armour)
		if bool(info.get("pvp", false)) and Spells.is_player(a.stats):
			d = pvp_damage(d)   # PVP BOWS
		if d > 0 and a.has_method("take_damage"):
			preload("res://scripts/bot_stats.gd").source = "arrow"   # 8-bots: the balance harness's counts
			if "hit_dir" in a:
				a.hit_dir = dir   # modern: knocked along the arrow's flight (flattened by push), not a swing drag
			a.take_damage(d, shooter)
	_end("hit")


static var _wt: Array = []


static func _weapon_types() -> Array:
	if _wt.is_empty():
		var c: Variant = Data.read_json(Data.build_dir.path_join("weapons/combat.json"))
		_wt = c.get("weapon_types", []) if c is Dictionary else []
	return _wt


func _end(why: String) -> void:
	gone = why
	queue_free()
