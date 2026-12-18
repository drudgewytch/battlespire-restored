extends RefCounted
## A computer player's body. It is the player's own player.gd (the 7i/7j body, step and slope rules, jumps, water,
## PlayerCombat, SpellCaster, Missile, Inventory) with `bot` set, wired into the level the way level_viewer.gd wires
## the own player, minus every screen. Its intents come from its brain only. Also the path follower (`Pilot`): turns a
## route into the player's move / yaw_delta intents at a limited turn rate, with the stuck handling a person uses (a
## hop, a side step, a fresh route).

const Player := preload("res://scripts/player.gd")
const Inventory := preload("res://scripts/inventory.gd")
const Items := preload("res://scripts/items.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const Jump := preload("res://scripts/jump.gd")
const Character := preload("res://scripts/character.gd")
const Water := preload("res://scripts/water.gd")
const PC := preload("res://scripts/player_constants.gd")


## A bot body for `slot` from a network character `carry` ({stats, items, caster}, CharacterMaker.finalize's shape
## with the race bonus applied), added to `level` at `at` (the feet).
static func make(level: Node, carry: Dictionary, slot: int, at: Vector3, team := 0) -> Node:
	var keep_sex: String = Items.player_sex   # the stats setter sets the items' sex for the own player's new items
	var p: Node = Player.new()
	p.bot = true
	p.bot_slot = slot
	p.name = "bot_%d" % slot
	p.team = team
	p.stats = carry["stats"]
	var inv := Inventory.new(int(p.stats["attributes"]["str"]))
	for it: Dictionary in carry.get("items", []):
		inv.items.append(it.duplicate(true))
	p.inventory = inv
	if carry.has("caster"):
		p.caster.restore(carry["caster"])
	Items.player_sex = keep_sex
	level.add_child(p)
	p.cam.current = false
	p.weapon_view.process_mode = Node.PROCESS_MODE_DISABLED
	for c: Node in p.weapon_view.get_children():
		if c is CanvasLayer:
			(c as CanvasLayer).visible = false
	if level.get("world_items") != null:
		p.combat.world_items = level.world_items
	if level.has_method("play_number"):
		p.caster.level_number = int(level.play_number())
	for k: String in ["level_scripts", "sigils", "vehicles", "lighting"]:
		if level.get(k) != null:
			p.set(k, level.get(k))
	equip_best(p)
	p.spawn_at(at)
	return p


## Wear the best of what is carried: the weapon the bot is most skilled with (damage range x skill), every armour slot's
## highest piece, arrows for a bow. The inventory's own equip rules decide what may be worn.
static func equip_best(p: Node) -> void:
	var inv: RefCounted = p.inventory
	var best_w: Variant = null
	var best_v := -1.0
	for it: Dictionary in inv.items:
		if Items.is_weapon(it) and inv.can_use(it):
			var v := weapon_value(p, it)
			if v > best_v:
				best_v = v
				best_w = it
	for it: Dictionary in inv.items:
		if int(it.get("type", -1)) == Items.ARROWS:
			inv.equip(it)
			break
	var by_slot := {}
	for it: Dictionary in inv.items:
		var t := int(it.get("type", -1))
		if (t in Items.ARMOUR_SLOTS or t == Items.CLOTHES) and inv.can_use(it):
			var s: int = Inventory.slot_for(it)
			var cur: Variant = by_slot.get(s)
			if cur == null or armour_value(it) > armour_value(cur):
				by_slot[s] = it
	for s: int in by_slot:
		if not is_same(inv.worn.get(s), by_slot[s]):
			inv.equip(by_slot[s])
	if best_w != null and not is_same(inv.weapon, best_w):
		if inv.equip(best_w) != "" and inv.weapon == null:
			pass   # a bow without arrows: bare hands
	# the second weapon goes in the second slot (the switch key's): the best one of the other kind (a bow beside a
	# blade, a blade beside a bow), else the next best: a bow picked up beside a blade takes the switch slot from
	# another blade (a person keeps the bow at hand to switch to); before, the slot was only filled when empty and a
	# found bow sat in the pack
	var main_is_bow: bool = inv.weapon is Dictionary and int((inv.weapon as Dictionary).get("type", -1)) in [8, 9, 10]
	var alt_is_bow: bool = inv.alternate is Dictionary and int((inv.alternate as Dictionary).get("type", -1)) in [8, 9, 10]
	if inv.alternate != null and not main_is_bow and not alt_is_bow and inv.items.any(func(it: Dictionary) -> bool:
			return int(it.get("type", -1)) in [8, 9, 10] and inv.can_use(it)):
		inv.alternate = null
	if inv.alternate == null:
		var main_bow: bool = inv.weapon is Dictionary and int((inv.weapon as Dictionary).get("type", -1)) in [8, 9, 10]
		var alt: Variant = null
		var alt_v := -1.0
		for it: Dictionary in inv.items:
			if is_same(it, inv.weapon) or not Items.is_weapon(it) or not inv.can_use(it):
				continue
			var v := weapon_value(p, it) + (1000.0 if (int(it.get("type", -1)) in [8, 9, 10]) != main_bow else 0.0)
			if v > alt_v:
				alt_v = v
				alt = it
		if alt != null:
			inv.alternate = alt
	p.sync_weapon()


## A weapon's worth to this body: its mean damage x (its skill + 20) (bows only with arrows worn).
static func weapon_value(p: Node, it: Dictionary, need_arrows := true) -> float:
	var wt: Array = Inventory._weapon_types()
	var t := int(it.get("type", -1))
	if t < 0 or t >= wt.size():
		return 0.0
	var w: Dictionary = wt[t]
	if t in [8, 9, 10] and need_arrows and not p.inventory.worn.has(Items.ARROWS):
		return 0.0
	var skill := int(p.stats.get("skills", {}).get(int(w.get("skill", 0)), 5))
	return (float(w.get("min", 1)) + float(w.get("max", 1))) * 0.5 * float(skill + 20) * (1.0 + 0.1 * float(it.get("material", 0)))


## Bare hands as a weapon: the punch's 2-4 (player_combat.gd BARE_MIN / BARE_MAX) x (Hand to Hand + 20).
static func bare_value(p: Node) -> float:
	return 3.0 * float(int(p.stats.get("skills", {}).get(Character.HAND_TO_HAND, 5)) + 20)


static func armour_value(it: Dictionary) -> float:
	return float(int(it.get("material", 0)) + 1) * (2.0 if int(it.get("type", -1)) in Items.ARMOUR_SLOTS else 0.5)


## The body lost where nobody walks: its spheres (a little shrunk, so a body only pressed against a wall doesn't count)
## crossing the level's faces, or hanging in the air (no floor under its centre or at its feet, not in water, not
## launched); `deep`: also standing inside a solid (inside_solid: only for a bot that has stalled there, as the
## original levels have faces turned the wrong way, where a walk spot can read as inside). Bloodpit: bodies pushed into
## a walkway brush and held up in a door jamb stayed so all match.
static func lost(p: Node, deep := false) -> bool:
	if bool(p.get("dead")) or int(p.get("riding_id")) >= 0 or not (p as Node3D).is_inside_tree():
		return false
	var sp: PhysicsDirectSpaceState3D = (p as Node3D).get_world_3d().direct_space_state
	var feet: Vector3 = (p as Node3D).global_position
	var ex: Array[RID] = [(p as CollisionObject3D).get_rid()]
	for hr: Array in PC.SPHERES:
		var sh := SphereShape3D.new()
		sh.radius = maxf(float(hr[1]) - 0.03, 0.03)
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = sh
		q.collision_mask = 1
		q.exclude = ex
		q.transform = Transform3D(Basis(), feet + Vector3(0, float(hr[0]), 0))
		if not sp.intersect_shape(q, 1).is_empty():
			return true
	if deep and inside_solid(sp, feet + Vector3(0, 0.45, 0), ex):
		return true
	if bool(p.get("in_water")) or bool(p.get("airborne")) or absf((p as CharacterBody3D).velocity.y) > 0.01:
		return false
	if not sp.intersect_ray(PhysicsRayQueryParameters3D.create(feet + Vector3(0, 0.05, 0), feet - Vector3(0, 0.35, 0), 1, ex)).is_empty():
		return false
	return not (p.has_method("_floor_at_feet") and p._floor_at_feet(sp))   # a ledge's hold (player.gd _edge_hold)


## Whether `at` is inside a solid of the level: in at least 3 of the 6 axis directions the first face met is met from
## behind (a level brush's faces point out of it; level_collision.gd makes them solid both ways, so a body that got in
## stays in, standing on the inside of its bottom face).
static func inside_solid(sp: PhysicsDirectSpaceState3D, at: Vector3, ex: Array[RID]) -> bool:
	var behind := 0
	for d: Vector3 in [Vector3.UP, Vector3.DOWN, Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
		var q := PhysicsRayQueryParameters3D.create(at, at + d * 30.0, 1, ex)
		var any := sp.intersect_ray(q)
		if any.is_empty():
			continue
		q.hit_back_faces = false
		var front := sp.intersect_ray(q)
		if front.is_empty() or (front["position"] as Vector3).distance_to(any["position"]) > 0.001:
			behind += 1
	return behind >= 3


## Put a lost body (lost(p, deep)) back on the walk: the nearest walkable spot of `nav` (bot_nav.gd refuge), as a person
## would get out with the respawn. Where it went, INF if it isn't lost or there is nowhere to go.
static func unstick(p: Node, nav: RefCounted, deep := false, wedged := false) -> Vector3:   # wedged: the brain saw it
	if nav == null or not (wedged or lost(p, deep)):
		return Vector3.INF
	var at: Vector3 = (p as Node3D).global_position
	var to: Vector3 = nav.refuge(at, 0.0)
	if to == Vector3.INF or to.distance_to(at) < 0.3:
		to = nav.refuge(at, 0.8)   # the walk mesh right under a solid it is inside: the next spot along
	if to == Vector3.INF:
		return Vector3.INF
	p.teleport_to(to + Vector3(0, 0.2, 0))
	return to


## The path follower: route points in, the player's intents out. One per bot.
## Corners: a route point is passed when the body is at it, or near it (CUT_M) with a straight walk to the point after
## (bot_nav.gd clear_line, when `nav` is set): no cutting across a ramp's side face or the lip of a walkway beside it.
## Stuck (no progress toward the point for STUCK_MS): first a step back along the way it came, then a running hop (a
## lip or a rail: the point higher, or the second time) or a step to the open side; the third time the caller re-plans (replan: a detour that keeps off the
## point it couldn't reach).
class Pilot:
	extends RefCounted
	const STUCK_MS := 1000.0
	const AT_M := 0.25            # at a corner (turning for the next one when the walk there is clear)
	const AT_TIGHT_M := 0.08      # at a corner, whatever the walk on
	const CUT_M := 0.6            # near enough to turn for the next one (when the walk there is clear)
	var route := PackedVector3Array()
	var goal := Vector3.INF
	var turn_rate := deg_to_rad(360.0)   # radians / s (the skill's)
	var nav: RefCounted = null    # bot_nav.gd: corners are cut only along a clear walk (none: the old 0.6 m rule)
	var _i := 0
	var _stuck_ms := 0.0
	var _last := Vector3.INF      # the point progress is measured toward
	var _best_d := INF
	var _hop_ms := 0.0
	var _side_ms := 0.0
	var _side := 1.0
	var _back_ms := 0.0
	var _back_to := Vector3.INF
	var _trail: Array = []        # where it was, every TRAIL_MS (the way back)
	var _trail_ms := 0.0
	var _cut_i := -1              # the corner whose cut was last checked, its answer and age (frames)
	var _cut_ok := false
	var _cut_age := 0
	var blocked := Vector3.INF    # the point it last stood stuck short of (replan keeps off it)
	var stuck_count := 0
	var arrive := 0.7
	const TRAIL_MS := 250.0

	func set_route(r: PackedVector3Array, g: Vector3) -> void:
		route = r
		goal = g
		# a goal off the walk mesh (a navmesh route stops at the nearest point to it): the last leg on to it only when
		# the body walks it, else the route's end is where it arrives (no pushing into a wall corner for the rest)
		if nav != null and not r.is_empty() and g != Vector3.INF and nav.has_method("clear_line"):
			var e: Vector3 = r[r.size() - 1]
			var far_up := absf(e.y - g.y) >= 1.2 and Vector2(e.x - g.x, e.z - g.z).length() < 4.0
			if far_up or (Vector2(e.x - g.x, e.z - g.z).length() > 0.3 and absf(e.y - g.y) < 1.2 and not nav.clear_line(e, g)):
				goal = e   # a goal on a ledge over the route's end (no way up there) too: no pushing at its wall
		_i = 0
		_stuck_ms = 0.0
		_cut_i = -1

	## After a third stuck spell on one route: a fresh route through a detour 1.5-4.5 m away (a person backs off and
	## tries another line): a spot the body walks to straight, whose way on doesn't come back past the point it stood
	## stuck short of; else one at random as before.
	func replan(nav_: RefCounted, p: Node3D, rng: RandomNumberGenerator) -> void:
		stuck_count = 0
		var g := goal
		var here := p.global_position
		var bq := blocked
		var best := PackedVector3Array()
		var best_c := INF
		if nav_.has_method("clear_line") and bq != Vector3.INF:
			var cands := []
			for r: float in [1.5, 3.0, 4.5]:
				for k in 12:
					var a := k * TAU / 12.0 + rng.randf() * 0.2
					var s: Vector3 = nav_.snap(here + Vector3(sin(a), 0, cos(a)) * r)
					var to_b := Vector2(bq.x - here.x, bq.z - here.z).normalized()
					var to_s := Vector2(s.x - here.x, s.z - here.z)
					if to_s.length() < 0.8 or absf(s.y - here.y) > 1.0 or to_s.normalized().dot(to_b) > 0.5:
						continue
					cands.append([to_s.length() + s.distance_to(g), s])
			cands.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
			var tried := 0
			for c: Array in cands:
				if tried >= 6:
					break
				var s: Vector3 = c[1]
				if not nav_.clear_line(here, s):
					continue
				tried += 1
				var r2: PackedVector3Array = nav_.path(s, g)
				var cost: float = here.distance_to(s) + nav_.length_of(r2, s)
				for q: Vector3 in r2.slice(0, 4):
					if q.distance_to(bq) < 0.6:
						cost += 20.0   # the way on goes back to the point it couldn't reach
						break
				if cost < best_c:
					best_c = cost
					best = PackedVector3Array([s])
					best.append_array(r2)
		if best.is_empty():
			var a2 := rng.randf() * TAU
			var side: Vector3 = nav_.snap(here + Vector3(sin(a2), 0, cos(a2)) * rng.randf_range(3.0, 5.0))
			best = nav_.path(here, side)
			best.append_array(nav_.path(side, g))
		set_route(best, g)

	## The route still ahead (from the point it walks to now).
	func ahead() -> PackedVector3Array:
		return route.slice(_i)

	func done(p: Node3D) -> bool:
		return goal == Vector3.INF or (_i >= route.size() and MonsterMath.dist2d(p.global_position, goal) < arrive * 100.0)

	func next_point(p: Node3D) -> Vector3:
		while _i < route.size():
			var q: Vector3 = route[_i]
			var flat := Vector2(q.x - p.global_position.x, q.z - p.global_position.z).length()
			var dy := absf(q.y - p.global_position.y)
			if _i == route.size() - 1:
				if flat < arrive and dy < 1.6:
					_i += 1
					continue
				return q
			# at a corner: on to the next point when the walk there is clear; else closer in first (a ramp's low corner
			# taken from beside the ramp: from 0.25 m off it the next leg runs up along the ramp's side face, which the
			# body can't climb onto)
			if (flat < AT_TIGHT_M and dy < 1.0) or (flat < CUT_M and dy < (1.0 if flat < AT_M else 1.6) and _may_cut(p, _i)):
				_i += 1
				continue
			return q
		return goal

	## Whether the body may turn for the point after corner `i` now: a straight walk from where it stands (checked
	## again every few frames while it closes in).
	func _may_cut(p: Node3D, i: int) -> bool:
		if nav == null or not nav.has_method("clear_line"):
			return true
		if _cut_i == i and _cut_age < 8:
			return _cut_ok
		_cut_i = i
		_cut_age = 0
		_cut_ok = nav.clear_line(p.global_position, route[i + 1])
		return _cut_ok

	## Intents toward the route this physics frame: {move, yaw_delta, jump}. `face_yaw` (not NAN) keeps the view on a
	## target while walking (strafing toward the point), else the body turns to the way it walks.
	func steer(p: Node3D, delta: float, face_yaw := NAN, rng: RandomNumberGenerator = null) -> Dictionary:
		if bool(p.get("in_water")):
			return _swim_steer(p, delta, face_yaw, rng)
		var out := {}
		_cut_age += 1
		if done(p):
			out["move"] = Vector2.ZERO
			if not is_nan(face_yaw):
				out["yaw_delta"] = turn_toward(float(p.get("yaw")), face_yaw, delta)
			return out
		var q := next_point(p)
		# fell off the route below its next point (the corner before it high over the feet too: not a steep ramp's
		# foot, whose next corner up the slope rises 1.5 m within 2.5 m): the caller re-plans
		var prev_y: float = route[_i - 1].y if _i > 0 and _i <= route.size() else p.global_position.y
		if (p as CharacterBody3D).is_on_floor() and q.y - p.global_position.y > 1.5 and prev_y - p.global_position.y > 0.8 \
				and Vector2(q.x - p.global_position.x, q.z - p.global_position.z).length() < 2.5:
			stuck_count = maxi(stuck_count, 3)
		_trail_ms += delta * 1000.0
		if _trail_ms >= TRAIL_MS:
			_trail_ms = 0.0
			_trail.append(p.global_position)
			if _trail.size() > 12:
				_trail.pop_front()
		var want := MonsterMath.yaw_to(p.global_position, q)
		var yaw := float(p.get("yaw"))
		var view := want if is_nan(face_yaw) else face_yaw
		var dy := turn_toward(yaw, view, delta)
		out["yaw_delta"] = dy
		var rel := wrapf(want - (yaw + dy), -PI, PI)   # the walk direction in the body's frame
		var mv := Vector2(-sin(rel), cos(rel))       # x strafe right, y forward (yaw 0 faces -z)
		if is_nan(face_yaw) and absf(rel) > 1.2:
			mv *= 0.3   # turning on the spot first, as a person does
		# stuck: no progress toward the next point for STUCK_MS (standing still, or sliding back and forth on a step)
		var dq := p.global_position.distance_to(q)
		if q != _last or dq < _best_d - 0.15:
			_last = q
			_best_d = dq
			_stuck_ms = 0.0
		elif _back_ms <= 0.0 and _side_ms <= 0.0 and _hop_ms <= 0.0:
			_stuck_ms += delta * 1000.0
		if _stuck_ms > STUCK_MS:
			_stuck_ms = 0.0
			_best_d = dq
			stuck_count += 1
			blocked = q
			var climb := q.y - p.global_position.y > 0.25
			_back_to = _way_back(p)
			if stuck_count == 1 and _back_to != Vector3.INF:
				_back_ms = 550.0   # a step back the way it came
			elif (climb and stuck_count <= 2) or stuck_count == 2:
				_hop_ms = Jump.charge_time(true) + 60.0   # the second time a hop either way (a lip, a rail)
			else:
				_side_ms = 600.0
				_side = _open_side(p, yaw, rng)
		if _back_ms > 0.0:
			_back_ms -= delta * 1000.0
			var rb := wrapf(MonsterMath.yaw_to(p.global_position, _back_to) - (yaw + dy), -PI, PI)
			mv = Vector2(-sin(rb), cos(rb))
			if Vector2(_back_to.x - p.global_position.x, _back_to.z - p.global_position.z).length() < 0.15:
				_back_ms = 0.0
		elif _side_ms > 0.0:
			_side_ms -= delta * 1000.0
			mv = Vector2(_side, 0.2)
		if _hop_ms > 0.0:
			_hop_ms -= delta * 1000.0
			out["jump"] = _hop_ms > 60.0   # held to charge, then released (player.gd _jump_step)
		elif mv.y > 0.8 and _tap == 0 and (p as CharacterBody3D).is_on_floor() and gap_ahead(p, want):
			_tap = 2
		if _tap > 0:
			out["jump"] = _tap == 2   # a tap: pressed one frame, released the next (a hop at walking speed)
			_tap -= 1
		out["move"] = mv
		return out

	# --- swimming (bloodpit bots floated after their routes' points on the pool's floor or up its sheer rim, against
	# the pillars, for 10-70 s) ---------------------------------------------------------------------
	var _exit := Vector3.INF      # where it climbs out (bot_nav.gd swim_exit)
	var _exit_ms := 0.0           # since the exit was picked
	var _bad_exits: Array = []    # exits it failed to reach (skipped while it swims)
	var _swim_best := INF
	var _swim_still_ms := 0.0
	var _swim_side_ms := 0.0
	var _swim_side := 1.0
	var _swim_tries := 0
	var _swim_to := Vector3.INF
	const EXIT_MS := 3000.0       # an exit is looked for afresh this often (the way on changes as it swims)
	const SWIM_STUCK_MS := 1200.0

	## In water the player's own inputs (water.gd): back up to the surface when under it (MOVE UP), on along the route
	## while its next point is in the water or a ledge it climbs out onto close by, else to the nearest place it climbs
	## out (a stair, a low rim; never a route point on the pool's floor or up a sheer wall); a side stroke when a
	## pillar holds it, another exit when that doesn't help.
	func _swim_steer(p: Node3D, delta: float, face_yaw: float, rng: RandomNumberGenerator) -> Dictionary:
		var out := {}
		var w := Water.level
		var fy := Water.float_feet(w)
		var here := p.global_position
		if here.y < fy - 0.05:
			out["vertical"] = 1.0
		_exit_ms += delta * 1000.0
		var tgt := Vector3.INF
		if not done(p):
			var q := next_point(p)
			var flat := Vector2(q.x - here.x, q.z - here.z).length()
			if q.y <= fy + 0.1 or (q.y <= Water.climb_top(w) and flat < 2.5):
				tgt = q
		if tgt == Vector3.INF:
			if (_exit == Vector3.INF or _exit_ms > EXIT_MS) and nav != null and nav.has_method("swim_exit"):
				_exit = nav.swim_exit(here, goal, _bad_exits)
				_exit_ms = 0.0
			tgt = _exit
		var yaw := float(p.get("yaw"))
		if tgt == Vector3.INF:
			out["move"] = Vector2.ZERO
			if not is_nan(face_yaw):
				out["yaw_delta"] = turn_toward(yaw, face_yaw, delta)
			return out
		var want := MonsterMath.yaw_to(here, tgt)
		var view := want if is_nan(face_yaw) else face_yaw
		var dy := turn_toward(yaw, view, delta)
		out["yaw_delta"] = dy
		var rel := wrapf(want - (yaw + dy), -PI, PI)
		var mv := Vector2(-sin(rel), cos(rel))
		if is_nan(face_yaw) and absf(rel) > 1.2:
			mv *= 0.3
		# held (a pillar, a stair's corner): a stroke to the open side; held again, another exit
		var d := Vector2(tgt.x - here.x, tgt.z - here.z).length()
		if tgt != _swim_to or d < _swim_best - 0.15:
			if tgt != _swim_to:
				_swim_tries = 0
			_swim_to = tgt
			_swim_best = d
			_swim_still_ms = 0.0
		elif _swim_side_ms <= 0.0:
			_swim_still_ms += delta * 1000.0
		if _swim_still_ms > SWIM_STUCK_MS:
			_swim_still_ms = 0.0
			_swim_best = d
			_swim_tries += 1
			if _swim_tries >= 3 and tgt == _exit:
				_bad_exits.append(_exit)
				if _bad_exits.size() > 6:
					_bad_exits.pop_front()
				_exit = Vector3.INF
				_swim_tries = 0
			elif _swim_tries >= 3:
				stuck_count = maxi(stuck_count, 3)   # a route point it can't swim to: the caller re-plans
				_swim_tries = 0
			else:
				_swim_side_ms = 700.0
				_swim_side = _open_side(p, yaw, rng)
		if _swim_side_ms > 0.0:
			_swim_side_ms -= delta * 1000.0
			mv = Vector2(_swim_side, 0.3)
		out["move"] = mv
		return out

	## Where to step back to: the latest trail spot 0.6-2.5 m away (the way it came), INF none.
	func _way_back(p: Node3D) -> Vector3:
		for k in range(_trail.size() - 1, -1, -1):
			var t: Vector3 = _trail[k]
			var d := t.distance_to(p.global_position)
			if d > 0.6 and d < 2.5 and absf(t.y - p.global_position.y) < 0.5:
				return t
		return Vector3.INF

	## The side to step to (1 right, -1 left of `heading`): the one with more room at waist height; a coin when even.
	func _open_side(p: Node3D, heading: float, rng: RandomNumberGenerator) -> float:
		var space := p.get_world_3d().direct_space_state
		var right := Vector3(cos(heading), 0, -sin(heading))
		var room := []
		for sgn: float in [1.0, -1.0]:
			var o := p.global_position + Vector3(0, 0.4, 0)
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(o, o + right * sgn * 1.0, 1))
			room.append(1.0 if hit.is_empty() else o.distance_to(hit["position"]))
		if absf(float(room[0]) - float(room[1])) > 0.2:
			return 1.0 if float(room[0]) > float(room[1]) else -1.0
		return -1.0 if (rng != null and rng.randf() < 0.5) else 1.0

	var _tap := 0
	var _gap_frame := 0

	## A gap a person hops: the floor half a metre ahead drops away (> 0.35 m) but the floor 1.3-1.9 m ahead is back near
	## the feet's height. Probed every fourth frame.
	func gap_ahead(p: Node3D, heading: float) -> bool:
		_gap_frame += 1
		if _gap_frame % 4 != 0:
			return false
		var fwd := Vector3(-sin(heading), 0, -cos(heading))
		var space := p.get_world_3d().direct_space_state
		var feet := p.global_position
		var near := _floor_y(space, feet + fwd * 0.5, feet.y)
		if near > feet.y - 0.35:
			return false
		for d: float in [1.3, 1.6, 1.9]:
			var far := _floor_y(space, feet + fwd * d, feet.y)
			if absf(far - feet.y) < 0.3:
				return true
		return false

	static func _floor_y(space: PhysicsDirectSpaceState3D, at: Vector3, y: float) -> float:
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(at.x, y + 0.4, at.z), Vector3(at.x, y - 3.0, at.z), 1))
		return float((hit["position"] as Vector3).y) if not hit.is_empty() else y - 10.0

	func turn_toward(yaw: float, want: float, delta: float) -> float:
		var d := wrapf(want - yaw, -PI, PI)
		var lim := turn_rate * delta
		return clampf(d, -lim, lim)
