extends CharacterBody3D
## A body that walks the level by the game's collision rules (player.gd and monster.gd share it). No input code: each
## physics frame it acts on `intents` (set by local input, an AI, tests, or later the network). intents = {move:
## Vector2 (x strafe right, y forward), turn: float (-1..1, + = left)
##              yaw_delta: float (radians, one-shot)}
## Jumps are launched with launch(); while airborne there is no air control (code).
## Position is at the feet.

const PC := preload("res://scripts/player_constants.gd")
const WaterRules := preload("res://scripts/water.gd")
const WORLD_LAYER := 1
const PLAYER_LAYER := 2   # players sit on their own layer so doors can detect them
const MONSTER_LAYER := 4

var intents: Dictionary = {}
var _on_mover := false   # last step touched a moving object (AnimatableBody3D)
var ride_moved := Vector3.ZERO   # how far _ride carried us this step (the floor's own movement; player footsteps)
var forced_velocity := Vector3.ZERO   # this step's horizontal velocity set from outside (the lunge), used once
var airborne := false     # launched by a jump: no air control until landing
var air_velocity := Vector3.ZERO
var _launch_vy := 0.0
var _was_falling := false
var _floor_static := false   # standing on a static floor last step
var _rest_at := Vector3.INF  # where the last collision step left the body (the idle shortcut's contacts are from there)
var _ride_body: Node3D = null    # the moving object under the feet last step
var _ride_prev := Vector3.ZERO
var _ride_prev_basis := Basis.IDENTITY
## The player only (code 0x4C0CF writes the local player's heading): a rotator under the feet turns the body too.
var turns_with_floor := false
## The player's floor probe catches floors in the air (code 0x2C5E1-0x2C75F: every frame it starts 32 units above the
## feet, and a floor at or above the feet is landed on, falling or jumping): the step-up runs airborne too, so a body
## that dips into a narrow seam steps onto the far edge instead of falling through. player.gd sets it; creatures
## have their own step rule (0x45C28) and keep stepping from a floor only.
var catch_floors := false
var _on_actor := false   # the last step ended resting on another actor's body (moved off it, not a floor)
var _dropping: Array = []   # actors this body is falling past (its slide off them was blocked)
## The feet's height the last time the body ended a step on a floor (NAN after a teleport until it lands): the floor
## a ledge hold keeps (player.gd _edge_hold), so only a body that stood at this height can be held there.
var stood_y := NAN
var body_radius := 0.0
var foot_shape: CollisionShape3D = null   # the port's thin foot under the spheres (_make_spheres)
var foot_radius := 0.0
## Swimming (water.gd; set by player.gd each step): no gravity, `swim_vy` m/s vertically (+ up), `swim_speed` m/s
## horizontally, no floor snap (code 0x2C70E: in water a floor is landed on only when touched), and steps up to
## `climb_height` without needing a floor under the feet (a floating player climbs out onto a ledge, 0x2C628).
var swimming := false
var swim_vy := 0.0
var swim_speed := 0.0
var climb_height := PC.STEP_HEIGHT

signal landed(speed: float)   # units/s, for fall damage


## Leave the ground with an upward speed (m/s) and a horizontal velocity kept until landing (code: jumps).
func launch(vy: float, horizontal: Vector3) -> void:
	_launch_vy = vy
	air_velocity = horizontal
	airborne = true
var yaw := 0.0
var walk_speed := PC.WALK_SPEED
## Sideways and backwards speeds as fractions of walk_speed (forward), and whether forward + strafe together is held to
## one key's length (MODERN) or adds up (ORIGINAL, the code). Creatures keep 1 / 1 / true: one speed in every
## direction, as before.
var side_factor := 1.0
var back_factor := 1.0
var normalise_diagonal := true
var max_fall := PC.MAX_FALL   # m/s; lowered by Slow Fall (player.gd)
var turn_speed := PC.TURN_SPEED


## An upright prism of `sides` flat sides standing in for a cylinder (its corners on the circle of `radius`). Godot
## Physics meets a cylinder's flat end as a circle, and its contact of that circle against an edge (a level triangle's,
## on an angled brush edge) can count an edge's end both inside the circle and as a crossing: three points for its
## two-point buffer, the "num_points >= max_clip" error and a contact lost that frame. A prism has no circle. Still
## flat-bottomed (see _make_body). At 8 sides it is at most 8% of the radius narrower between corners. (the frame rate
## tanked once bots moved): 16 sides cost every body contact about a third more physics time than the cylinders (8 bots
## on L9: 6.0 -> 7.9 ms a frame); 8 sides is back at the cylinders' 6.0.
static func upright_prism(radius: float, height: float, sides := 8) -> ConvexPolygonShape3D:
	var pts := PackedVector3Array()
	for k in sides:
		var a := TAU * float(k) / float(sides)
		pts.append(Vector3(cos(a) * radius, -height / 2.0, sin(a) * radius))
		pts.append(Vector3(cos(a) * radius, height / 2.0, sin(a) * radius))
	var shape := ConvexPolygonShape3D.new()
	shape.points = pts
	return shape


func _make_body(radius: float, height: float) -> void:
	var shape := upright_prism(radius, height)
	body_radius = radius
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position.y = height / 2.0
	add_child(cs)
	floor_snap_length = PC.STEP_DOWN
	# The original carries only what stands on a mover: the object under the feet adds its per-tick movement
	# (code, 0x401C1). That's done explicitly in _ride(); Godot's own platform carrying is off, because it
	# also dragged a player pressed against a rising door up with it.
	platform_floor_layers = 0
	platform_wall_layers = 0
	floor_max_angle = deg_to_rad(PC.MAX_SLOPE_DEG)


## The player's body as the code's: the sphere list 0xED6EA ([height over the feet, radius] each) over a thin
## flat-bottomed foot that stands for the code's centre floor probe. `body_radius` is the widest sphere's.
func _make_spheres(spheres: Array, foot_r: float, foot_top: float) -> void:
	# A prism, not a cylinder (upright_prism). A capsule was tried first: its rounded bottom rode up stair edges a
	# little at a time, and the stair groups' camera then rose up to 3x faster a frame (_pb_stairs_tests)
	var foot := upright_prism(foot_r, foot_top)
	foot_radius = foot_r
	var fc := CollisionShape3D.new()
	fc.shape = foot
	fc.position.y = foot_top / 2.0
	add_child(fc)
	foot_shape = fc
	body_radius = 0.0
	for hr: Array in spheres:
		var sh := SphereShape3D.new()
		sh.radius = float(hr[1])
		var cs := CollisionShape3D.new()
		cs.shape = sh
		cs.position.y = float(hr[0])
		add_child(cs)
		body_radius = maxf(body_radius, float(hr[1]))
	floor_snap_length = PC.STEP_DOWN
	platform_floor_layers = 0
	platform_wall_layers = 0
	floor_max_angle = deg_to_rad(PC.MAX_SLOPE_DEG)


func _physics_process(delta: float) -> void:
	_walk(delta)


## Physics frames one move spans: Godot moves a body by velocity x one physics step, so a creature updated once per
## game frame (every 2nd physics frame) has its velocity scaled by this for the call and back after. 1 for the player
## (every frame): the plain call.
var slide_frames := 1


func slide_over() -> void:
	if slide_frames == 1:
		move_and_slide()
		return
	velocity *= slide_frames
	move_and_slide()
	velocity /= slide_frames


func _walk(delta: float) -> void:
	var i := intents
	yaw += float(i.get("turn", 0.0)) * turn_speed * delta + float(i.get("yaw_delta", 0.0))
	rotation = Vector3(0, yaw, 0)
	var mv: Vector2 = i.get("move", Vector2.ZERO)
	var dir: Vector3
	if side_factor == 1.0 and back_factor == 1.0 and normalise_diagonal:
		dir = transform.basis * Vector3(mv.x, 0.0, -mv.y)
		dir.y = 0.0
		if dir.length() > 1.0:
			dir = dir.normalized()
	else:
		if normalise_diagonal and mv.length() > 1.0:
			mv = mv.normalized()
		var m := Vector2(mv.x * side_factor, mv.y * (back_factor if mv.y < 0.0 else 1.0))
		dir = transform.basis * Vector3(m.x, 0.0, -m.y)
		dir.y = 0.0
	var horizontal := dir * (swim_speed if swimming else walk_speed)
	if forced_velocity != Vector3.ZERO:
		horizontal = forced_velocity
		forced_velocity = Vector3.ZERO
	if airborne:
		horizontal = air_velocity   # code: no air control; the launch speed carries on along the heading
	# the idle shortcut keeps the last step's floor contact, so only for a body still where that step left it: one
	# moved since by anything else (a knockback's push off a figure, a teleport, a hand-set position) collides again
	# and falls if nothing holds it (bots and players left hanging in the air for the rest of a match, bloodpit)
	if horizontal == Vector3.ZERO and not swimming and is_on_floor() and _floor_static and not _on_mover and not _on_actor and not airborne \
			and absf(velocity.y) < 0.001 and global_position.is_equal_approx(_rest_at):
		velocity = Vector3.ZERO
		intents.erase("yaw_delta")
		return   # standing still on the floor: nothing to collide (saves the physics step for idle bodies)
	if horizontal != Vector3.ZERO and not _step_allowed(horizontal * delta):
		horizontal = Vector3.ZERO   # the step is refused; the body stays put
	velocity.x = horizontal.x
	velocity.z = horizontal.z
	floor_snap_length = 0.0 if swimming else PC.STEP_DOWN
	_held = false
	if swimming:
		velocity.y = swim_vy   # code (0x3FC85): no gravity step in water, only the explicit vertical moves
		_launch_vy = 0.0
	elif _launch_vy > 0.0:
		velocity.y = _launch_vy
		_launch_vy = 0.0
	elif (is_on_floor() and not airborne and not _on_actor) or _edge_hold():
		velocity.y = 0.0
	else:
		velocity.y = maxf(velocity.y - PC.GRAVITY * delta, -PC.MAX_FALL)   # code: 392 units/s^2, 1000 units/s
		if max_fall < PC.MAX_FALL and velocity.y < -max_fall:
			velocity.y = -max_fall   # Slow Fall (player.gd)
			_on_fall_capped()
	var falling := -velocity.y
	_ride()
	var pre := global_position
	var v0 := velocity
	var inside := _actors_inside()
	var stepped := _try_step_up(horizontal * delta)
	slide_over()
	_actors_done(inside)
	if stepped and airborne and catch_floors and not swimming and not _airborne_catch_ok(pre.y + v0.y * delta * slide_frames):
		# 7l, code (0x2C70E-0x2C75F): with the jump flag set ([0x16FFAD]) only a floor at or above the feet is landed on;
		# the step-up's snap would put the feet back on a floor below them (the floor jumped from, on the launch frame and
		# while rising): no step-up, the move as it is
		global_position = pre
		velocity = v0
		stepped = false
		slide_over()
	if not stepped:
		_after_slide(pre)
	if airborne and is_on_wall() and _wall_over_ray():
		air_velocity = Vector3.ZERO   # code: hitting a wall zeroes the carried speed
	_on_actor = _slide_off_actor() or _slide_off_lip()
	var on_floor := (is_on_floor() and not _on_actor) or _held
	if is_on_floor() and not _on_actor:
		stood_y = global_position.y
	if on_floor and (airborne or _was_falling) and not swimming:   # code (0x3FC85): in water the fall speed is 0
		airborne = false
		landed.emit(falling * 100.0)   # landing speed, units/s
	_was_falling = not on_floor
	# the idle shortcut needs firm ground under the feet this step (a lift that moved away from a body that
	# just landed on it leaves is_on_floor() true without contact: keep stepping so it falls onto it)
	# standing on a moving object (lift, platform, door): never skip the collision step, which carries us
	_floor_static = false
	_on_mover = false
	for k in get_slide_collision_count():
		var col := get_slide_collision(k)
		var collider := col.get_collider()
		if collider is AnimatableBody3D:
			_on_mover = true
		if collider is StaticBody3D and col.get_normal().y > 0.7:   # (an AnimatableBody3D is one too)
			_floor_static = true
	if stepped:
		var snap := move_and_collide(Vector3.DOWN * (climb_height + (0.0 if swimming else 0.05)))   # a swimmer ends no deeper
		velocity.y = 0.0
		if (airborne or _was_falling) and not swimming and snap != null and snap.get_normal().y > 0.7:
			# A floor caught in the air (catch_floors) is a landing at the speed of the fall (code: the probe's floor
			# ends the fall, 0x2C70E), not a gentle one on the next frame
			airborne = false
			_was_falling = false
			landed.emit(falling * 100.0)
		if snap != null and snap.get_normal().y > 0.7:
			stood_y = global_position.y
	_rest_at = global_position
	intents.erase("yaw_delta")


var _actor_probe: PhysicsShapeQueryParameters3D = null


## Another actor's body already inside this one (a remote player's figure set down by its snapshots, a lunge's
## knockback, a respawn on the spot) is left out of this step's collision, and the body is moved off it sideways.
## Godot's recovery took the shortest way out of the figure's cylinder, which for a body standing inside it is down
## through the floor: the player ended under the map. The code has no actor collision at all, only a move refused
## within 40 units of another actor's feet (0x2B502), so nothing in it ever moves a body down. The player and bots only
## (catch_floors): one shape query a frame. Returns the bodies excepted; _actors_done puts them back. the bodies this
## walker passes through (collision exceptions) by RID. Godot keeps an exception after its body is deleted; reading the
## exceptions then logs "body is null" for it and returns null (the script error on a load). Every exception goes
## through pass_through / stop_passing, and prune_exceptions drops deleted ones.
var _passing := {}   # RID -> the body


func pass_through(c: PhysicsBody3D) -> void:
	if c == null or not is_instance_valid(c):
		return
	add_collision_exception_with(c)
	_passing[c.get_rid()] = c


func stop_passing(c: Variant) -> void:
	if c is PhysicsBody3D and is_instance_valid(c):
		remove_collision_exception_with(c)
		_passing.erase((c as PhysicsBody3D).get_rid())


func prune_exceptions() -> void:
	for rid: RID in _passing.keys():
		if not is_instance_valid(_passing[rid]):   # deleted (a body only out of the tree keeps its RID: kept)
			PhysicsServer3D.body_remove_collision_exception(get_rid(), rid)
			_passing.erase(rid)


func _actors_inside() -> Array:
	if not _passing.is_empty():
		prune_exceptions()   # before anything reads the exceptions: a deleted body's would read as null
	if not catch_floors or (collision_mask & ~WORLD_LAYER) == 0 or not is_inside_tree():
		return []
	if _actor_probe == null:
		var cyl := CylinderShape3D.new()
		cyl.radius = body_radius
		cyl.height = PC.BODY_TOP
		_actor_probe = PhysicsShapeQueryParameters3D.new()
		_actor_probe.shape = cyl
	_actor_probe.collision_mask = collision_mask & ~WORLD_LAYER
	# A shape query ignores collision exceptions, so a host's bot found its own figure (excepted) inside it every
	# frame, a snapshot behind, and was pushed off it along its way: nearly twice the walk. Bodies this one never
	# collides with aren't actors in its way.
	var ex: Array[RID] = [get_rid()]
	for c: PhysicsBody3D in get_collision_exceptions():
		if c != null:   # an exception added outside pass_through whose body is gone
			ex.append(c.get_rid())
	_actor_probe.exclude = ex
	_actor_probe.transform = Transform3D(Basis(), global_position + Vector3(0, PC.BODY_TOP / 2.0, 0))
	var out := []
	var excepted := get_collision_exceptions()   # already passed through (Etherealness): not pushed off, kept excepted
	for h: Dictionary in get_world_3d().direct_space_state.intersect_shape(_actor_probe, 4):
		var c: Object = h.get("collider")
		if c is PhysicsBody3D and c != self and not out.has(c) and not excepted.has(c):
			out.append(c)
	for c: PhysicsBody3D in out:
		pass_through(c)
		var away := global_position - c.global_position
		away.y = 0.0
		if away.length() < 0.001:
			away = global_basis.z   # right on top of it: step back along the facing
		var other_r: float = c.get("body_radius") if c.get("body_radius") != null else 0.4
		var need := body_radius + other_r + 0.01 - (global_position - c.global_position).slide(Vector3.UP).length()
		if need > 0.0:
			move_and_collide(away.normalized() * need)   # the world still stops it (a wall behind)
	return out


func _actors_done(inside: Array) -> void:
	for c: Variant in inside:
		stop_passing(c)


## 7l: after an airborne step-up, whether the snap down finds a floor at or above `feet_y` (the feet after this step's
## own fall or rise): the code's jump lands only on such a floor (0x2C70E-0x2C75F).
func _airborne_catch_ok(feet_y: float) -> bool:
	var c := move_and_collide(Vector3.DOWN * (climb_height + 0.05), true)
	if c == null or c.get_normal().y <= 0.7:
		return false
	return global_position.y - c.get_travel().length() >= feet_y - 0.001


## Whether a wall touched this step reaches the code's wall ray, 30 units over the feet (0x2C3C6): only a move that ray
## crosses is refused, so only then does the carried speed of a jump go. A riser lower than that under the thin foot (a
## hop onto a 30-unit rim from beside it, play 3) leaves the jump going, and its top is caught.
func _wall_over_ray() -> bool:
	for k in get_slide_collision_count():
		var col := get_slide_collision(k)
		if absf(col.get_normal().y) < 0.7 and col.get_position().y >= global_position.y + PC.WALL_RAY - 0.03:
			return true
	return false


## Add this body to `parent` already at `pos`, then drop it onto the floor there. Adding first and moving
## after would leave it at the origin for a physics step, where it can shove whatever stands there.
func place(parent: Node, pos: Vector3) -> void:
	position = pos if not (parent is Node3D) else (parent as Node3D).global_transform.affine_inverse() * pos
	parent.add_child(self)
	# The floor search waits for the first physics step: physics queries made while a level is still being
	# built (same frame as its collision) miss floors that aren't registered yet.
	_pending_floor = true
	_pending_pos = pos
	_floor_tries = FLOOR_TRIES


## After a level change the new level's floors can reach the physics space a step or more after its creatures first look
## for them. So a placed body with nothing under it looks again for this many steps before it stays where it was put.
const FLOOR_TRIES := 15
var _floor_tries := 0
var _pending_floor := false
var _pending_pos := Vector3.ZERO
var _pending_reach := 0.0       # how far below an arrival's spot its floor is looked for
const ARRIVAL_TRIES := 6
var _arrival_tries := 0         # steps left to look again for a floor within a longer reach
var _pending_arrival := false   # the pending floor search is an interior door's arrival (arrive_at), not a spawn's


## Finish a place(): drop onto the floor once physics is ready. True if it did (skip the rest of the step).
func _settle() -> bool:
	if not _pending_floor:
		return false
	if _floor_tries > 0 and not _pending_arrival:
		_floor_tries -= 1
		if _floor_under_place(_pending_pos).is_empty():
			return true
	_floor_tries = 0
	_pending_floor = false
	if _pending_arrival:
		if _arrival_tries > 0 and _arrival_floor(_pending_pos).is_empty():
			_arrival_tries -= 1   # the ground just switched on may reach the physics space some steps later
			_pending_floor = true
			return true
		_pending_arrival = false
		_land_within(_pending_pos)
	else:
		spawn_at(_pending_pos)
	return true


## The code's player object over the feet (0: the object is at the feet, 0x2C75F; was 0.23 for a measured 0.95 m
## eye) and the reach of the code's floor probe around the object (0x2C599-0x2C75F): a floor
## up to 32 units over it (the probe starts at y - 32, 0xD5B9C; a floor at or above the object is stepped onto) or up
## to 25 under it (0xD5BB4: the snap down) is landed on; anything else is a fall from where the object is.
const ARRIVE_OBJECT_OVER_FEET := 0.0
const ARRIVE_ABOVE := 0.32
const ARRIVE_BELOW := 0.25


## `object_pos` is the code's object. The new zone's collision was only just switched on, so the floor is looked for on
## the next physics step (as teleport_to).
## `reach`: a dry floor this far below counts too (interiors.gd EXIT_REACH).
func arrive_at(object_pos: Vector3, reach := 0.0) -> void:
	_pending_reach = maxf(reach, ARRIVE_BELOW)
	_arrival_tries = ARRIVAL_TRIES if reach > ARRIVE_BELOW else 0
	velocity = Vector3.ZERO
	global_position = object_pos - Vector3(0, ARRIVE_OBJECT_OVER_FEET, 0)
	stood_y = NAN
	airborne = false   # a teleport ends any jump
	air_velocity = Vector3.ZERO
	_launch_vy = 0.0
	_floor_static = false
	_on_teleported()
	reset_physics_interpolation()
	_pending_floor = true
	_pending_pos = object_pos
	_pending_arrival = true


func _arrival_floor(object_pos: Vector3) -> Dictionary:
	return get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(
		object_pos + Vector3(0, ARRIVE_ABOVE, 0), object_pos - Vector3(0, _pending_reach, 0), WORLD_LAYER, [get_rid()]))


## The code's floor probe around an arrival's object: the feet on a floor within its reach, else left in the air
## (the object where the code puts it) to fall.
func _land_within(object_pos: Vector3) -> void:
	var hit := _arrival_floor(object_pos)
	if not hit.is_empty() and object_pos.y - (hit["position"] as Vector3).y > ARRIVE_BELOW \
			and (WaterRules.in_water((hit["position"] as Vector3).y, WaterRules.level) or absf((hit["normal"] as Vector3).y) < cos(floor_max_angle)):
		hit = {}   # past the code's own reach only dry, level ground is stepped down onto
	velocity = Vector3.ZERO
	global_position = (hit["position"] as Vector3) + Vector3(0, 0.01, 0) if not hit.is_empty() \
		else object_pos - Vector3(0, ARRIVE_OBJECT_OVER_FEET, 0)
	# Set down here, not falling: the height it stands at, so the code's edge hold (player.gd _edge_hold) still keeps
	# an arrival beside a wall with no floor under its centre (L5's INTOMB door), as it did before the hold needed a
	# height the body had stood at
	stood_y = global_position.y
	_floor_static = false   # the floor contact is the old place's: collide this step (the idle shortcut would hold it)
	reset_physics_interpolation()


## A teleport into collision that was only just switched on (interiors.gd): go to `pos` now and look for the
## floor again on the next physics step (queries in the same step can miss shapes just enabled).
func teleport_to(pos: Vector3) -> void:
	spawn_at(pos)
	_pending_floor = true
	_pending_pos = pos


## The level's floor under a place, up to 20 m down (empty: none).
func _floor_under_place(pos: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3(0, 0.1, 0), pos - Vector3(0, 20, 0), WORLD_LAYER, [get_rid()])
	return get_world_3d().direct_space_state.intersect_ray(q)


## Put the feet on the floor under `pos`, as the game does at spawn (x, z from the marker, y = floor
## height there). Without a floor within 20 m, the feet go to `pos` itself.
func spawn_at(pos: Vector3) -> void:
	velocity = Vector3.ZERO
	var hit := _floor_under_place(pos)
	global_position = (hit["position"] as Vector3) + Vector3(0, 0.01, 0) if not hit.is_empty() else pos
	stood_y = NAN   # until the first step lands it
	airborne = false   # a teleport ends any jump
	air_velocity = Vector3.ZERO
	_launch_vy = 0.0
	_on_teleported()
	reset_physics_interpolation()   # a teleport: don't smooth it


var _step_wall := false   # the last probe found a wall taller than a step in the way
var step_probes := 0      # for tests: probes made (the perf guard keeps wall-sliding monsters cheap)


## Climb a ledge up to STEP_HEIGHT: if moving on the floor is blocked but the same move from
## STEP_HEIGHT higher is clear, lift the body first (the following slide and drop finish the step).
## The three probes are pure queries and the step needs all three to agree (blocked low, room above, clear
## raised), so the order they run in changes only the cost, never the answer. A body pressed against a wall
## taller than a step (last probe: blocked low and raised) usually still is: it tries the raised probe first,
## one probe instead of three (perf: wall-sliding monsters made the probes the top per-frame AI cost).
func _try_step_up(motion: Vector3) -> bool:
	if not (is_on_floor() or swimming or (catch_floors and _launch_vy <= 0.0)) or motion.length() < 0.0001:
		_step_wall = false
		return false
	var up := Vector3.UP * climb_height
	var raised := global_transform.translated(up)
	var raised_clear := false
	if _step_wall:
		if not _wall_recheck_due():
			return false
		step_probes += 1
		if test_move(raised, motion):
			return false   # still a wall higher than a step: the full check would refuse too
		raised_clear = true
	step_probes += 1
	if not test_move(global_transform, motion):
		_step_wall = false
		return false
	step_probes += 1
	if test_move(global_transform, up):
		return false
	if not raised_clear:
		step_probes += 1
		if test_move(raised, motion):
			_step_wall = true
			return false
	_step_wall = false
	global_position += up
	return true



## Actors are never floors (code): the move test (0x2C299) only refuses a move ending within 40 units (3D,
## 0x2B502) of another actor's feet, and the floor is probed from world faces alone, so nothing holds a body up
## on top of a creature. The port's actors are solid cylinders, so a body whose feet came to rest on another
## actor is moved horizontally off it (away from its axis, else along the facing) and falls from there. True
## if it was resting on one this step.
func _slide_off_actor() -> bool:
	_release_dropped()
	var under: Node3D = null
	var world_floor := false
	for k in get_slide_collision_count():
		var col := get_slide_collision(k)
		if col.get_normal().y <= 0.7:
			continue
		var c := col.get_collider()
		if c is CharacterBody3D:
			under = c
		else:
			world_floor = true
	if under == null or world_floor:
		return false
	var away := global_position - under.global_position
	away.y = 0.0
	var other_r: float = under.get("body_radius") if under.get("body_radius") != null else 0.0
	var need := body_radius + other_r + 0.02 - away.length()
	if away.length() < 0.001:
		away = -global_basis.z
		away.y = 0.0
	if need > 0.0 and away.length() > 0.001:
		var was := global_position
		move_and_collide(away.normalized() * need)
		if (global_position - was).length() < need * 0.5 and not _dropping.has(under) and under is PhysicsBody3D:
			# The slide off was blocked (a wall, or a third body), so the body stayed up there and each push and step
			# lifted it on: it falls past the actor instead, as in the code, where actors are never floors
			pass_through(under as PhysicsBody3D)
			_dropping.append(under)
			return true
	velocity.y = 0.0   # resting builds no fall speed (a body held there by walls would land as from a great height)
	return true


## An actor fallen past is solid again once the feet are down at its level or the bodies are apart.
func _release_dropped() -> void:
	for c: Variant in _dropping.duplicate():
		if not is_instance_valid(c):
			_dropping.erase(c)
			continue
		var o := c as Node3D
		var apart := Vector2(global_position.x - o.global_position.x, global_position.z - o.global_position.z).length()
		var other_r: float = o.get("body_radius") if o.get("body_radius") != null else 0.4
		if global_position.y <= o.global_position.y + 0.05 or apart > body_radius + other_r + 0.02:
			stop_passing(o)
			_dropping.erase(c)


## A body of spheres (the player's and bots', _make_spheres) can come to rest with an upper sphere on a ledge's lip and
## nothing under its foot: Godot counts the tilted contact as a floor (under floor_max_angle) and stops there, so the
## body hung on the side of the ledge, neither falling nor climbing. The code has no such floor (its floor is the
## centre's probe, 0x2C5E1; a sphere's contact is only slid along, 0x2CAC9). A floor contact over the foot's top with
## no floor under the foot is moved off horizontally (away from the contact, enough to clear it) and the body falls
## on, as off another actor. True if it was resting on one this step.
func _slide_off_lip() -> bool:
	if foot_shape == null or swimming or not is_on_floor():
		return false
	var lip: KinematicCollision3D = null
	var top := global_position.y + PC.FOOT_TOP + 0.005
	for k in get_slide_collision_count():
		var col := get_slide_collision(k)
		if col.get_normal().angle_to(Vector3.UP) > floor_max_angle + 0.01:
			continue
		if col.get_collider() is CharacterBody3D:
			continue
		if col.get_position().y <= top:
			return false   # the foot stands on something
		lip = col
	if lip == null:
		return false
	var sp := get_world_3d().direct_space_state
	var r := foot_radius
	for o: Vector3 in [Vector3.ZERO, Vector3(r, 0, 0), Vector3(-r, 0, 0), Vector3(0, 0, r), Vector3(0, 0, -r)]:
		var q := PhysicsRayQueryParameters3D.create(global_position + o + Vector3(0, 0.02, 0), global_position + o - Vector3(0, 0.05, 0), WORLD_LAYER, [get_rid()])
		if not sp.intersect_ray(q).is_empty():
			return false   # a floor under the foot: standing, the sphere only grazes something
	var away := global_position - lip.get_position()
	away.y = 0.0
	if away.length() < 0.001:
		away = lip.get_normal()
		away.y = 0.0
	if away.length() < 0.001:
		away = global_basis.z
	var need := body_radius + 0.01 - away.length()
	if need > 0.0:
		move_and_collide(away.normalized() * need)
	velocity.y = minf(velocity.y, 0.0)
	return true


## Whether a body sliding along a wall taller than a step looks for a step this physics frame. Every frame for
## the player; monster.gd paces its creatures to the original's update rate.
func _wall_recheck_due() -> bool:
	return true


## Hook (the player): no floor under the body, yet it keeps its height (code 0x2C770-0x2C7FF). False by default.
var _held := false


func _edge_hold() -> bool:
	return false


## On a floor as the code counts it: resting on one, or held at its edge with no floor under the centre (the floor
## object kept, 0x2C7D6).
func standing_on_floor() -> bool:
	return is_on_floor() or _held


## Hook (the player): checks the slide just made from `pre` (no step taken). Nothing by default.
func _after_slide(_pre: Vector3) -> void:
	pass


## Whether a horizontal step of `motion` may be taken. Bodies may step anywhere by default (the player can
## walk off ledges and fall); monster.gd applies the game's floor-probe rule.
func _step_allowed(_motion: Vector3) -> bool:
	return true


## Carried by the moving object under the feet (code: the floor object's per-tick delta is added).
func _ride() -> void:
	# the floor contact from the last step (no extra ray: this runs for every monster every frame)
	var at := global_position
	var body: Node3D = null
	for k in get_slide_collision_count():
		var col := get_slide_collision(k)
		if col.get_normal().y > 0.7 and col.get_collider() is AnimatableBody3D:
			body = col.get_collider()
	if body != null and body == _ride_body and not airborne:
		var moved := body.global_position - _ride_prev
		if moved.length() > 0.00001:
			global_position += moved
			_on_mover = true
		if turns_with_floor:
			# code (0x4BFD9 -> 0x4C0CF): a rotator under the player takes its yaw step off the heading and swings
			# the player round the object's origin by it; only the yaw step (da1), not a turn on another axis
			var step := (body.global_transform.basis * _ride_prev_basis.inverse()).orthonormalized()
			var da := step.get_euler(EULER_ORDER_YXZ).y
			if absf(da) > 0.000001:
				var o := body.global_position
				global_position = o + (global_position - o).rotated(Vector3.UP, da)
				yaw += da
				rotation = Vector3(0, yaw, 0)
				_on_mover = true
	ride_moved = global_position - at
	_ride_body = body
	_ride_prev = body.global_position if body else Vector3.ZERO
	_ride_prev_basis = body.global_transform.basis if body else Basis.IDENTITY


## Hook for subclasses: the fall speed was held at max_fall this step.
func _on_fall_capped() -> void:
	pass


## Hook for subclasses: a spawn or teleport just happened.
func _on_teleported() -> void:
	pass
