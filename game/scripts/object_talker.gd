extends Node3D
## A level object that talks (STRU 108 on an object, not a creature spawn; code 0x584C6, object kind 6).
## Sits at the object's position as the conversation's speaker; using the object's body opens the talk
## (the body carries meta "talker"). Not a monster: talk tables use the First row, clips the script's code.
## a named talker flat (a flat with a STRU 108 code that isn't a creature spawn) is one too (attach_flats): the
## select (code 0x4CF0A, kind 0x21 -> 0x4D5A4) needs it within 100 units (pick depth), runs the flat's use trigger
## (0x4ABA1, cause 0x10), then opens the conversation (0x584C6). Its sprite is the lighting's flat; the port gives
## it a pick-only body (FLAT_LAYER: nothing collides with it, only the select ray sees it).

var talk_code := ""
var spawn := {}          # {"id": object id}: the talker's id for local flags
var dead := false
var mesh: Node3D = null
var body: CollisionObject3D = null
var _hidden_ms := 0.0
var _layer := 0
var flat := false        # a named talker flat (attach_flats)
var zone := ""           # its interior ("" = the level)
var zone_of: Callable    # () -> the zone the player is in (a flat's sprite shows only in its own zone)
const FLAT_LAYER := 16   # port: a layer no movement or projectile mask includes; the select ray (all layers) does
const FLAT_PICK_M := 1.0 # code (0x4D5B5): a flat is selected within 100.0 units (the pick depth [0x5E7DB4])


static func attach_all(root: Node3D, objects: Array, bodies: Dictionary, _conv: Node) -> Array:
	var out := []
	for o: Dictionary in objects:
		if str(o.get("talk", "")) == "":
			continue
		var t: Node3D = load("res://scripts/object_talker.gd").new()
		t.name = "talker_%d" % int(o["id"])
		t.talk_code = str(o["talk"]).to_upper()
		t.spawn = {"id": int(o["id"])}
		t.mesh = root.find_child(str(o.get("node", "")), true, false) as Node3D
		var b: Variant = bodies.get(int(o["id"]))
		if b is CollisionObject3D:
			t.body = b
			t._layer = (b as CollisionObject3D).collision_layer
			(b as Node).set_meta("talker", t)
		root.add_child(t)
		if t.mesh:
			t.global_position = t.mesh.global_position
		out.append(t)
	return out


## The named talker flats of `flats` (the level's and its interiors'; not creature spawns, not multiplayer-only): a
## talker each at the flat's position, its sprite (the lighting's flat with that meta "flat_id") and a pick-only body
## sized to the sprite, under its interior's root so it is selectable only there (interiors._zone_on).
static func attach_flats(root: Node3D, flats: Array, sprites: Array, zone_roots: Dictionary, zone_of_fn: Callable) -> Array:
	var by_id := {}
	for mi: Node in sprites:
		if mi.has_meta("flat_id"):
			by_id[int(mi.get_meta("flat_id"))] = mi
	var out := []
	for f: Dictionary in flats:
		var file := str(f.get("file", "")).to_lower()
		if str(f.get("talk", "")) == "" or file in ["monster1", "monster2"] or not (f.get("pos") is Array):
			continue
		if preload("res://scripts/level_collision.gd").removed_here(f):
			continue   # multiplayer-only (STRU 122 = 1): not in a single-player level
		var id := int(f["id"])
		var t: Node3D = load("res://scripts/object_talker.gd").new()
		t.name = "talker_%d" % id
		t.talk_code = str(f["talk"]).to_upper()
		t.spawn = {"id": id}
		t.flat = true
		t.zone = str(f.get("zone", ""))
		t.zone_of = zone_of_fn
		t.mesh = by_id.get(id) as Node3D
		var p: Array = f["pos"]
		var at := Vector3(p[0], p[1], p[2])
		var size := Vector2(0.6, 1.8)   # assumed for a flat without a sprite
		if t.mesh is MeshInstance3D and (t.mesh as MeshInstance3D).mesh is QuadMesh:
			size = ((t.mesh as MeshInstance3D).mesh as QuadMesh).size
		var sb := StaticBody3D.new()
		sb.name = "talker_flat_%d" % id
		sb.collision_layer = FLAT_LAYER
		sb.collision_mask = 0
		var cs := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = maxf(size.x * 0.35, 0.1)   # the sprite turns to the view: a slim upright cylinder
		cyl.height = maxf(size.y, 0.2)
		cs.shape = cyl
		sb.add_child(cs)
		sb.set_meta("talker", t)
		var parent: Node3D = zone_roots.get(t.zone, root) if t.zone != "" else root
		parent.add_child(sb)
		sb.global_position = at   # code: the sprite is centred on POSI
		t.body = sb
		t._layer = FLAT_LAYER
		root.add_child(t)
		t.global_position = at
		out.append(t)
	return out


## True when `from` (the eye) is close enough to select this talker along `dir` (unit): a flat by its pick depth
## (code: 100 units), anything else by the caller's rule.
func in_pick_range(from: Vector3, dir: Vector3) -> bool:
	return not flat or (global_position - from).dot(dir) <= FLAT_PICK_M


## Saved games: gone for good or for a while.
func snapshot() -> Dictionary:
	return {"dead": dead, "hidden_ms": _hidden_ms}


func restore(d: Dictionary) -> void:
	dead = bool(d.get("dead", false))
	_hidden_ms = float(d.get("hidden_ms", 0.0))
	_set_present(not dead and _hidden_ms <= 0.0)


## TELEPORT_n: gone for n seconds.
func hide_for(seconds: float) -> void:
	_hidden_ms = seconds * 1000.0
	_set_present(false)


## KILL / TELEPORT_0: gone for good.
func remove_from_level() -> void:
	dead = true
	_set_present(false)


func _set_present(on: bool) -> void:
	if mesh and flat:
		mesh.set_meta("gone", not on)   # interiors.gd keeps a gone flat hidden through zone changes
		mesh.visible = on and (not zone_of.is_valid() or str(zone_of.call()) == zone)
	elif mesh:
		mesh.visible = on
	if body:
		body.collision_layer = _layer if on else 0


func _process(delta: float) -> void:
	if _hidden_ms > 0.0 and not dead:
		_hidden_ms -= delta * 1000.0
		if _hidden_ms <= 0.0:
			_set_present(true)
