extends Node
## Vehicles (GAME.EXE, code unless marked).
##
## Boats (models "boat" / "boat2": model flag 0x10 at load 0x23DD5, single player only) and the play 5 balloon
## ("l8balon1", found at load 0x240BE, its load position kept as home). Select boards one (boat 0x4D84D, balloon
## 0x4D984): the player takes the vehicle's position and the vehicle follows the player (0x4DAA1 / 0x4DB30). EXIT
## VEHICLE (0x41151) or Select again gets off (0x4D907 / 0x4DA13): the vehicle stays where it is and the player is
## left standing in it (the next floor probe finds its floor). The ride itself is player.gd's _ride_step; the rules
## and the per-level state are here.
##
## Port conventions: positions here are the code's object (the vehicle's origin); the player's feet sit
## OBJECT_OVER_FEET under it (water.gd), so the eye is the code's eye. A boat's `yaw` is its model's
## Godot yaw (level.py godot_rotation: Ry(+a1)); its course is the player's forward for that same Godot yaw, which is
## the code's heading word 0x7FF - a1 (0x3F6A6): the object angle sense is the player's mirrored.

const Water := preload("res://scripts/water.gd")
const Settings := preload("res://scripts/settings.gd")

const BOAT_MODELS := ["boat", "boat2"]          # code (0x23DD5): "boat.3d" / "boat2.3d"
const BALLOON_MODEL := "l8balon1"               # code (0x240BE): "l8balon1.3d"
const OBJECT_OVER_FEET := Water.OBJECT_OVER_FEET
const WORLD_LAYER := 1
const ACTOR_LAYERS := 2 | 4                     # players and creatures (the actor test 0x2B502)

## The ride's collision spheres (0x2C459-0x2C555), Godot offsets from the object in metres and radii: the boat's list
## 0xED77E, (0, -10, +-90) r 35 and (0, -10, 0) r 20, turned by the boat's heading (+0x10, 0x2C47B); the balloon's
## 0xED7C8, (0, -700, 0) r 700 and (0, -50, 0) r 50, never turned. A hit on any level object refuses the whole move.
const BOAT_SPHERES := [[Vector3(0, 0.10, -0.90), 0.35], [Vector3(0, 0.10, 0.0), 0.20], [Vector3(0, 0.10, 0.90), 0.35]]
const BALLOON_SPHERES := [[Vector3(0, 7.0, 0), 7.0], [Vector3(0, 0.5, 0), 0.5]]

const BOAT_TURN := 0.5          # code (0x3F217-0x3F270): LEFT / RIGHT turn the boat at half the turn rate
const BALLOON_SPEED := 0.5      # code (0x3F5C6, 0x3F7B5, 0x3F8D8, 0x3F9DA, 0x41CE5): forward / strafe halved
const CLIMB := 1.6              # code (0x3FFAC, 0x4000F): MOVE UP / DOWN ms x 160 / 1000 (fractions carried)
const ROCK_PERIOD_MS := 2000.0  # code (0x4DADC-0x4DB1A): first angle := k - 10, k = (now % 2000) / 50 folded at 20
const ROCK_STEP_MS := 50.0
const ROCK_UNITS := 10.0
const RETURN_MS := 20000.0      # code (0x21A84): 20 s after the player left it (or stopped standing in it)
const RETURN_SPEED := 1.5       # code (0x21AE1, 0x21B4E): ms x 150 / 1000 (fractions carried)
const RETURN_HIGH := 30.0       # code (0xD578D, 0xD5791): 3000 above the player -> jump to 3000 over home
const HOME_SNAP := 0.30         # code (0xD5789): at home x, z and less than 30 above home -> home
const HOME_EPS := 0.001         # port: the code compares x, z exactly; the port's float transforms get this much slack
const OFF_PROBE := 0.30         # code: the floor probe starts 30 above the object (0x2C5AA): the player stands in it
const ORIGINAL_FRAME_S := 1.0 / 15.0   # the original's frame (ORIGINAL VEHICLES' step for a touching ride)
const SUBSTEP := 0.15           # code (0x3FD0A): a frame whose forward step reaches 15 units is cut into 15-unit sub-steps
const CODE_BOAT_TURN := 3.0     # code (0x3F1BD, 0x3F217-0x3F270): LEFT / RIGHT turn a boat turn rate x 6 / 2 units/s

var entries := {}       # object id -> {kind, mesh, body, pos (object, Godot), yaw, scale, home, idle_ms, rider}
var player: Node = null # the local player (the return rule's height test and "standing on it")
var clock_ms := 0.0     # the rock's clock (the original's game clock 0x421FBC; pauses with the tree)
var net_shared: Node = null   # boarding is the host's (Enter 50 / granted 52 / denied 53, Leave 51)


## "boat", "balloon" or "" for a model name (any case, with or without ".3d").
static func kind_of(model: String) -> String:
	var m := model.to_lower().trim_suffix(".3d")
	if m in BOAT_MODELS:
		return "boat"
	if m == BALLOON_MODEL:
		return "balloon"
	return ""


## The rock (0x4DAA1 / 0x4DB75) in angle units at `ms`: a 2 s triangle -10 .. +10. The original steps every 50 ms;
## modern carries the fraction (a smooth rock; ORIGINAL VEHICLES keeps the steps).
static func rock_units(ms: float, original: bool) -> float:
	var k := fposmod(ms, ROCK_PERIOD_MS) / ROCK_STEP_MS
	if original:
		k = floorf(k)
	if k > 20.0:
		k = 40.0 - k
	return k - ROCK_UNITS


## A boat's pose: the level's Rz.Rx.Ry(-a1) with the rock as the first angle, in Godot axes Rx(a0) * Ry(a1).
static func boat_basis(yaw: float, rock: float) -> Basis:
	return Basis(Vector3.RIGHT, rock * TAU / 2048.0) * Basis(Vector3.UP, yaw)


## The boat's course for its model yaw (0x3F6A6: heading word 0x7FF - a1 = the player's forward at Godot yaw +a1).
static func course(yaw: float) -> Vector3:
	return Basis(Vector3.UP, yaw) * Vector3(0, 0, -1)


## The balloon left alone (0x21A0C), after RETURN_MS: at home x, z it snaps home when less than 30 above it, else
## sinks; away from home it rises until 30 m over the player's object, then jumps to 30 m over home.
static func home_step(pos: Vector3, home: Vector3, player_object_y: float, dt_ms: float) -> Vector3:
	var d := RETURN_SPEED * dt_ms / 1000.0
	if absf(pos.x - home.x) < HOME_EPS and absf(pos.z - home.z) < HOME_EPS:
		if pos.y - home.y < HOME_SNAP:
			return home
		return pos - Vector3(0, d, 0)
	if pos.y - player_object_y <= RETURN_HIGH:
		return pos + Vector3(0, d, 0)
	return Vector3(home.x, home.y + RETURN_HIGH, home.z)


## Find the vehicles among the level's objects (after interiors and machinery: their bodies are made by
## level_collision.gd, which gives every vehicle its own body).
func setup(bodies: Dictionary, objects: Array) -> void:
	for o: Dictionary in objects:
		var k := kind_of(str(o.get("model", "")))
		var id := int(o.get("id", -1))
		if k == "" or not bodies.has(id):
			continue
		var body: Node3D = bodies[id]
		var mesh := body.get_parent() as Node3D
		if mesh == null:
			continue
		var b := mesh.global_basis
		var e := {"kind": k, "mesh": mesh, "body": body, "pos": mesh.global_position,
			"yaw": atan2(b.orthonormalized().z.x, b.orthonormalized().x.x),   # exact for Rx(a0) * Ry(a1)
			"scale": b.get_scale(), "base": b,
			"home": mesh.global_position, "idle_ms": 0.0, "rider": null}
		body.set_meta("vehicles", self)
		entries[id] = e


func entry(id: int) -> Dictionary:
	return entries.get(id, {})


func balloon_id() -> int:
	for id: int in entries:
		if entries[id]["kind"] == "balloon":
			return id
	return -1


func _physics_process(delta: float) -> void:
	var ms := delta * 1000.0
	clock_ms += ms
	for id: int in entries:
		var e: Dictionary = entries[id]
		var r: Variant = e["rider"]
		if r != null and is_instance_valid(r) and (r as Node).is_in_group("net_remote"):
			# Another player's ride follows its figure (the code's record +0x3C)
			e["pos"] = (r as Node3D).global_position + Vector3(0, OBJECT_OVER_FEET, 0)
			if e["kind"] == "boat":
				e["yaw"] = -float(r.yaw) if Settings.original_vehicles() else float(r.yaw)
		elif e["kind"] == "balloon" and e["rider"] == null:
			_return_step(e, ms)
		pose(e)


## 0x21A0C: only while nobody rides it. Standing in it keeps restamping (the timer never runs out).
func _return_step(e: Dictionary, ms: float) -> void:
	if player == null or not is_instance_valid(player):
		return   # no local player (the fly-camera viewer): the height rule has nothing to measure from
	if player.get("floor_body") == e["body"]:
		e["idle_ms"] = 0.0
		return
	e["idle_ms"] = float(e["idle_ms"]) + ms
	if float(e["idle_ms"]) < RETURN_MS:
		return
	var py: float = (player as Node3D).global_position.y + OBJECT_OVER_FEET
	var was: Vector3 = e["pos"]
	e["pos"] = home_step(was, e["home"], py, ms)
	if was.distance_to(e["pos"]) > 1.0 and is_instance_valid(e["mesh"]):
		pose(e)
		(e["mesh"] as Node3D).reset_physics_interpolation()   # the jump over home isn't a glide


## The model where its state says (a boat rocks whether ridden or not; the balloon never turns).
func pose(e: Dictionary) -> void:
	var mesh: Node3D = e["mesh"]
	if not is_instance_valid(mesh):
		return
	var b: Basis = e["base"]
	if e["kind"] == "boat":
		b = boat_basis(float(e["yaw"]), rock_units(clock_ms, Settings.original_vehicles())).scaled_local(e["scale"])
	mesh.global_transform = Transform3D(b, e["pos"])


# --- boarding and getting off -------------------------------------------------------------------------------------

## Select on a vehicle (0x4D1F9 boats, 0x4D21A the balloon). True if the Select did something.
func use(id: int, by: Node) -> bool:
	var e := entry(id)
	if e.is_empty() or by == null:
		return false
	var cur := int(by.get("riding_id"))
	if cur == id:
		get_off(by)
		return true
	if cur >= 0:
		# a different boat while in a boat: 0x4D907 clears the pointer with the clicked boat, but the ridden one stays
		# the player's child and the draw (0x4DAA1) sets the pointer again: nothing happens. The balloon from a boat
		# (or a boat from the balloon) would hold both rides at once in the original: refused.
		return entry(cur)["kind"] == "boat" and e["kind"] == "boat"
	if net_shared != null and net_shared.started:
		return net_shared.ask_board(id, by)   # the host decides (0x68009 / 0x6269F)
	board(id, by)
	return true


## Boarding (0x4D84D / 0x4D984): the player takes the vehicle's position; a boat also gives its heading word. The raw
## copy (0x4D8DD) mirrors the view against the boat's course (the object angle sense is the player's mirrored); modern
## turns the view to the course, ORIGINAL VEHICLES keeps the copy.
func board(id: int, by: Node) -> void:
	var e := entry(id)
	if e.is_empty():
		return
	e["rider"] = by
	var yaw := float(by.get("yaw"))
	if e["kind"] == "boat":
		yaw = -float(e["yaw"]) if Settings.original_vehicles() else float(e["yaw"])
	by.call("begin_ride", id, e["pos"] - Vector3(0, OBJECT_OVER_FEET, 0), yaw)


## Getting off (0x4D907 / 0x4DA13): the vehicle stays; the balloon's idle time starts (player +0x2BC := now).
func get_off(by: Node) -> void:
	var id := int(by.get("riding_id"))
	var e := entry(id)
	if net_shared != null and not e.is_empty():
		net_shared.left_vehicle(id)   # Leave 51 (0x682DB)
	if not e.is_empty():
		e["rider"] = null
		e["idle_ms"] = 0.0
		by.call("end_ride", e["pos"], e["body"])
	else:
		by.call("end_ride", (by as Node3D).global_position + Vector3(0, OBJECT_OVER_FEET, 0), null)


## A teleport while riding (an interior door, the Teleport spell, a machinery teleport): the vehicle stays where it is
## and the ride ends without moving the player (the code has no check: the vehicle would follow).
func release(by: Node) -> void:
	var e := entry(int(by.get("riding_id")))
	if net_shared != null and not e.is_empty():
		net_shared.left_vehicle(int(by.get("riding_id")))
	if not e.is_empty():
		e["rider"] = null
		e["idle_ms"] = 0.0


## The ridden vehicle follows its rider (0x4DAA1 / 0x4DB30): `object_pos` is the code's object.
func follow(id: int, object_pos: Vector3, yaw: float) -> void:
	var e := entry(id)
	if e.is_empty():
		return
	e["pos"] = object_pos
	if e["kind"] == "boat":
		e["yaw"] = yaw
	pose(e)


## Whether a ride's move to `object_pos` (with the boat at `yaw`) is refused (0x2C299 riding branch): the vehicle's
## spheres against level objects (everything on the world layer but the vehicle's own body), then the rider's body
## against other actors (0x2B502, run before the riding branch). The code refuses any move whose spheres touch
## something at the new position (0x78B20: a polygon counts when its plane is within r of a sphere's centre on either
## side, 0x79710, and the centre projects inside it, 0x794D0, or an edge comes within r, 0x79760), so a vehicle that
## starts touching (play 5's boat 110: its stern sphere 5.2 units into a pier) moves only by a step that clears the
## contact in one go. Modern lets a vehicle that already touches something at `from_pos` / `from_yaw` make a move that
## doesn't press deeper (a stuck vehicle backs off); a vehicle that touches nothing is held to the code's rule. Items
## and sacks dropped in play aren't level objects (the callback 0x2D109 takes kind 6 only), so they never block a ride.
func blocked(id: int, object_pos: Vector3, yaw: float, by: CollisionObject3D, from_pos: Variant = null, from_yaw := 0.0,
		frame_scale := 1.0, turn_scale := 1.0) -> bool:
	var e := entry(id)
	if e.is_empty():
		return false
	var space := by.get_world_3d().direct_space_state
	var excl: Array[RID] = [by.get_rid()]
	if is_instance_valid(e["body"]):
		excl.append((e["body"] as CollisionObject3D).get_rid())
	var boat: bool = e["kind"] == "boat"
	var escape: bool = from_pos is Vector3 and not Settings.original_vehicles()
	var spheres: Array = BOAT_SPHERES if boat else BALLOON_SPHERES
	var test_pos := object_pos
	var test_yaw := yaw
	if from_pos is Vector3 and Settings.original_vehicles() and frame_scale > 1.0:
		for s: Array in spheres:
			if _depth(space, s, from_pos, from_yaw if boat else 0.0, excl) > 0.0:
				test_pos = from_pos + (object_pos - (from_pos as Vector3)) * frame_scale
				test_yaw = from_yaw + (yaw - from_yaw) * turn_scale
				break
	for s: Array in spheres:
		var d := _depth(space, s, test_pos, test_yaw if boat else 0.0, excl)
		if d <= 0.0:
			continue
		if not escape:
			return true
		var d0 := _depth(space, s, from_pos, from_yaw if boat else 0.0, excl)
		if d0 <= 0.0 or d > d0:
			return true
	var cyl := CylinderShape3D.new()
	cyl.radius = maxf(float(by.get("body_radius")), 0.01)
	cyl.height = 1.10
	var qa := PhysicsShapeQueryParameters3D.new()
	qa.shape = cyl
	qa.transform = Transform3D(Basis(), object_pos - Vector3(0, OBJECT_OVER_FEET, 0) + Vector3(0, cyl.height / 2.0, 0))
	qa.collision_mask = ACTOR_LAYERS
	qa.exclude = excl
	return not space.intersect_shape(qa, 1).is_empty()


## How far one sphere ([offset, radius]) at `object_pos` turned by `yaw` presses into level objects: 0 when clear.
static func _depth(space: PhysicsDirectSpaceState3D, sphere: Array, object_pos: Vector3, yaw: float, excl: Array[RID]) -> float:
	var sh := SphereShape3D.new()
	sh.radius = float(sphere[1])
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = sh
	q.transform = Transform3D(Basis(), object_pos + Basis(Vector3.UP, yaw) * (sphere[0] as Vector3))
	q.collision_mask = WORLD_LAYER
	q.exclude = excl
	var hits := space.intersect_shape(q, 32)
	var solid := false
	var skip: Array[RID] = excl.duplicate()
	for h: Dictionary in hits:
		var c: Object = h.get("collider")
		if c is Node and c.has_meta("world_items") and (c as Node).get_parent() == c.get_meta("world_items"):
			skip.append((c as CollisionObject3D).get_rid())   # a dropped item or sack (world_items.gd), not a level object
		else:
			solid = true
	if not solid:
		return 0.0
	q.exclude = skip
	var pts := space.collide_shape(q, 128)
	var d := 0.0001   # touching with no contact pair still counts
	for k in range(0, pts.size() - 1, 2):
		d = maxf(d, (pts[k] as Vector3).distance_to(pts[k + 1]))
	return d


# --- saved games ----------------------------------------------------------------------------------------------------

## Each vehicle's place, heading and (balloon) idle time; the ride itself is the player's ("riding").
func snapshot() -> Dictionary:
	var list := []
	for id: int in entries:
		var e: Dictionary = entries[id]
		list.append({"id": id, "pos": e["pos"], "yaw": float(e["yaw"]), "idle_ms": float(e["idle_ms"])})
	return {"clock_ms": clock_ms, "list": list}


func restore(d: Dictionary) -> void:
	clock_ms = float(d.get("clock_ms", clock_ms))
	for v: Variant in d.get("list", []):
		if not (v is Dictionary):
			continue
		var e := entry(int(v.get("id", -1)))
		if e.is_empty():
			continue
		if v.get("pos") is Vector3:
			e["pos"] = v["pos"]
		e["yaw"] = float(v.get("yaw", e["yaw"]))
		e["idle_ms"] = float(v.get("idle_ms", 0.0))
		e["rider"] = null
		pose(e)
		if is_instance_valid(e["mesh"]):
			(e["mesh"] as Node3D).reset_physics_interpolation()
